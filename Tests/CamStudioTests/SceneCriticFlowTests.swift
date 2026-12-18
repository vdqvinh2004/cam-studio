import Darwin
import Foundation
import StudioCore
import StudioMedia
import Testing
@testable import StudioProviders
@testable import CamStudio

private enum CriticFlowFixture {
    static let shotID = UUID()
    static let baseRevisionID = UUID()
    static let route = ProviderRoute(provider: .claude, capability: .scene)!

    static func scene(titleY: Double = 0.5) -> SceneV1 {
        SceneV1(style: .review, palette: ["#101010", "#F5F5F5"],
                background: .init(top: "#101010", bottom: "#202020"),
                nodes: [
                    SceneNode(id: "card", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "p0"),
                    SceneNode(id: "title", kind: .text, x: 0.5, y: titleY, slot: .productName, size: 0.05,
                              color: "p1", align: .center, weight: .regular),
                    SceneNode(id: "price", kind: .text, x: 0.5, y: 0.7, slot: .label("price"), size: 0.04,
                              color: "p1", align: .center, weight: .regular),
                ])
    }

    static func approval() throws -> (SceneApprovalBatch, ProviderAuthorization, ExecutableIdentity) {
        let executable = try #require(ExecutableIdentity.inspect(URL(filePath: "/bin/zsh")))
        let identity = ProviderCLIIdentity(executable: executable, version: "1.2.3")
        let request = SceneApprovalRequest(route: route, identity: identity, shotID: shotID, baseRevisionID: baseRevisionID,
                                           style: .review, inputs: .init(shotBrief: "Review the Cam Flask."),
                                           context: .init(productName: "Cam Flask"))
        let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                  paidFallbackDisabled: true, cliIdentity: identity)
        return (SceneApprovalBatch(approving: request), authorization, executable)
    }

    static func reply(_ draft: SceneShotModel.Draft, _ claim: SceneApprovalBatch.Claim) -> (SceneShotModel.Draft, ProviderSceneReply) {
        (draft, .init(operationID: claim.operation.id, payload: draft.scene.canonicalBytes))
    }

    static let lintFinding = Finding(source: .lint, kind: .textOverflow, nodeID: "title",
                                     text: .init(en: "Title text is too wide.", vi: "Chữ tiêu đề quá rộng."))
    static let criticFinding = Finding(source: .critic, kind: .contrast, nodeID: nil,
                                       text: .init(en: "Heading contrast is low.", vi: "Độ tương phản tiêu đề thấp."))
}

private actor HeldDraft {
    let draft: SceneShotModel.Draft
    private var entered = false
    private var entryWaiters: [CheckedContinuation<Void, Never>] = []
    private var released: SceneShotModel.Draft?
    private var result: CheckedContinuation<SceneShotModel.Draft, Never>?

    init(_ draft: SceneShotModel.Draft) { self.draft = draft }

    func waitForEntry() async {
        if entered { return }
        await withCheckedContinuation { entryWaiters.append($0) }
    }

    func fetch() async -> SceneShotModel.Draft {
        entered = true
        for waiter in entryWaiters { waiter.resume() }
        entryWaiters.removeAll()
        if let released { return released }
        return await withCheckedContinuation { result = $0 }
    }

    func release() {
        released = draft
        if let result {
            self.result = nil
            result.resume(returning: draft)
        }
    }
}

private actor CallCounter {
    private var count = 0
    func increment() { count += 1 }
    func current() -> Int { count }
}

@Suite(.serialized) @MainActor struct SceneCriticFlowTests {
    @Test func findingsListShowsEachFindingAndAccessibleDescription() async throws {
        let model = SceneShotModel(shotID: CriticFlowFixture.shotID,
                                   baseRevisionID: CriticFlowFixture.baseRevisionID, style: .review)
        let scene = CriticFlowFixture.scene()
        let findings = [CriticFlowFixture.lintFinding, CriticFlowFixture.criticFinding]

        let candidate = try model.present(.init(scene: scene, findings: findings, validation: .init()))
        #expect(candidate != nil)
        #expect(model.phase == .ready)
        #expect(model.findings == findings)
        #expect(model.findings.map(\.source) == [.lint, .critic])
        #expect(model.findings.map(\.kind) == [.textOverflow, .contrast])
        #expect(model.findings[0].text[.en] == "Title text is too wide.")
        #expect(model.findings[1].text[.vi] == "Độ tương phản tiêu đề thấp.")
        #expect(model.findings[0].nodeID == "title")
        #expect(model.findings[1].nodeID == nil)

        #expect(model.description(.en) == SceneDescription.describe(scene).en)
        #expect(model.description(.vi) == SceneDescription.describe(scene).vi)
        #expect(model.description(.en).contains("product name"))
        #expect(model.description(.vi).contains("tên sản phẩm"))

        let englishView = SceneShotView(model: model, language: .en)
        #expect(englishView.showsFindingsList)
        #expect(SceneShotView.findingsIdentifier == "camstudio.sceneShot.findings")
        #expect(englishView.findingRows.map(\.identifier) == ["camstudio.sceneShot.finding.0", "camstudio.sceneShot.finding.1"])
        #expect(englishView.findingRows[0].accessibilityLabel.contains("Title text is too wide."))
        #expect(englishView.findingRows[1].accessibilityLabel.contains("Heading contrast is low."))
        let vietnameseView = SceneShotView(model: model, language: .vi)
        #expect(vietnameseView.findingRows[0].identifier == "camstudio.sceneShot.finding.0")
        #expect(vietnameseView.findingRows[0].accessibilityLabel.contains("Chữ tiêu đề quá rộng."))
        #expect(vietnameseView.findingRows[1].identifier == "camstudio.sceneShot.finding.1")
        #expect(vietnameseView.findingRows[1].accessibilityLabel.contains("Độ tương phản tiêu đề thấp."))
    }

    @Test func candidateAcceptAndDiscardKeepAcceptedSceneSeparateFromPreview() throws {
        let model = SceneShotModel(shotID: CriticFlowFixture.shotID,
                                   baseRevisionID: CriticFlowFixture.baseRevisionID, style: .review)
        let firstScene = CriticFlowFixture.scene(titleY: 0.4)
        _ = try model.present(.init(scene: firstScene, findings: [CriticFlowFixture.lintFinding], validation: .init()))
        let firstCandidate = try #require(model.candidate)
        #expect(model.previewScene == firstScene)
        #expect(model.acceptedScene == nil)

        let discarded = model.discard()
        #expect(discarded == firstCandidate)
        #expect(model.candidate == nil)
        #expect(model.previewScene == nil)
        #expect(model.findings.isEmpty)
        #expect(model.phase == .empty)
        #expect(throws: SceneShotModel.Issue.noCandidate) {
            _ = try model.accept(acceptedHead: model.baseRevisionID)
        }

        let acceptedScene = CriticFlowFixture.scene(titleY: 0.6)
        _ = try model.present(.init(scene: acceptedScene, findings: [CriticFlowFixture.criticFinding], validation: .init()))
        #expect(model.candidate != nil)
        let accepted = try model.accept(acceptedHead: model.baseRevisionID)
        #expect(accepted == acceptedScene)
        #expect(model.acceptedScene == acceptedScene)
        #expect(model.previewScene == acceptedScene)
        #expect(model.candidate == nil)
        #expect(model.phase == .ready)
        #expect(model.attempt.outcome == .candidate)
    }

    @Test func staleHeadDiscardsCandidateAndLateAcceptFails() throws {
        let model = SceneShotModel(shotID: CriticFlowFixture.shotID,
                                   baseRevisionID: CriticFlowFixture.baseRevisionID, style: .review)
        let scene = CriticFlowFixture.scene()
        let newHead = UUID()

        _ = try model.present(.init(scene: scene, findings: [CriticFlowFixture.lintFinding], validation: .init()))
        let candidate = try #require(model.candidate)
        #expect(model.discardStale(acceptedHead: newHead) == [candidate])
        #expect(model.candidate == nil)
        #expect(model.previewScene == model.acceptedScene)
        #expect(model.findings.isEmpty)

        #expect(model.failure == .staleHead)
        #expect(try model.present(.init(scene: scene, findings: [CriticFlowFixture.criticFinding], validation: .init())) == nil)
        #expect(model.candidate == nil)
        #expect(model.previewScene == model.acceptedScene)
        #expect(model.acceptedScene == nil)
        #expect(model.findings.isEmpty)
        #expect(model.phase == .empty)

        let lateModel = SceneShotModel(shotID: CriticFlowFixture.shotID,
                                       baseRevisionID: CriticFlowFixture.baseRevisionID, style: .review)
        _ = try lateModel.present(.init(scene: scene, findings: [CriticFlowFixture.criticFinding], validation: .init()))
        #expect(lateModel.candidate != nil)
        #expect(throws: Candidate.Failure.staleBase) {
            _ = try lateModel.accept(acceptedHead: newHead)
        }
        #expect(lateModel.failure == .staleHead)
        #expect(lateModel.candidate == nil)
        #expect(lateModel.previewScene == lateModel.acceptedScene)
        #expect(lateModel.acceptedScene == nil)
        #expect(lateModel.findings.isEmpty)
        #expect(lateModel.phase == .empty)
    }

    @Test func cancelDuringFollowUpDropsLateResultAndRestoresPreviousPreview() async throws {
        let (approval, authorization, executable) = try CriticFlowFixture.approval()
        let model = SceneShotModel(approval: approval)
        let firstScene = CriticFlowFixture.scene(titleY: 0.4)
        let lateScene = CriticFlowFixture.scene(titleY: 0.6)
        let lint = CriticFlowFixture.lintFinding
        let critic = CriticFlowFixture.criticFinding

        let draftTask = try #require(model.runCall(acceptedHead: model.baseRevisionID, authorization: authorization) { claim in
            try #require(claim.consent.consume(for: claim.operation, executable: executable))
            claim.consent.reportSpawned()
            return CriticFlowFixture.reply(.init(scene: firstScene, findings: [lint]), claim)
        })
        await draftTask.value
        #expect(model.phase == .ready)
        let originalCandidate = try #require(model.candidate)
        #expect(model.previewScene == firstScene)
        #expect(model.findings == [lint])

        let held = HeldDraft(.init(scene: lateScene, findings: [critic], validation: .init()))
        let followUp = try #require(model.runCall(acceptedHead: model.baseRevisionID, authorization: authorization) { claim in
            try #require(claim.consent.consume(for: claim.operation, executable: executable))
            claim.consent.reportSpawned()
            return CriticFlowFixture.reply(await held.fetch(), claim)
        })
        await held.waitForEntry()
        #expect(model.phase == .loading)
        #expect(model.actualCallCount == 2)

        let loadingView = SceneShotView(model: model, language: .en)
        #expect(loadingView.cancelAction?.identifier == "camstudio.sceneShot.cancel")
        #expect(loadingView.cancelAction?.accessibilityLabel.contains("Cancel scene request") == true)
        loadingView.cancelSceneRequest()
        #expect(model.phase == .ready)
        await held.release()
        await followUp.value

        #expect(model.phase == .ready)
        #expect(model.previewScene == firstScene)
        #expect(model.findings == [lint])
        #expect(model.candidate == originalCandidate)
        #expect(model.description(.en) == SceneDescription.describe(firstScene).en)
        #expect(model.attempt.callsUsed == 2)
        #expect(model.attempt.outcome == .cancelled)
        #expect(model.actualCallCount == 2)
        #expect(model.approval?.callsUsed == 2)
    }

    @Test func shownCallCountMatchesActualCallsAndRefusesAFourthCall() async throws {
        let (approval, authorization, executable) = try CriticFlowFixture.approval()
        let model = SceneShotModel(approval: approval)
        let scene = CriticFlowFixture.scene()
        let counter = CallCounter()
        #expect(model.shownCallCount == 3)
        #expect(model.actualCallCount == 0)

        func run() -> Task<Void, Never>? {
            model.runCall(acceptedHead: model.baseRevisionID, authorization: authorization) { claim in
                try #require(claim.consent.consume(for: claim.operation, executable: executable))
                claim.consent.reportSpawned()
                await counter.increment()
                return CriticFlowFixture.reply(.init(scene: scene, findings: [CriticFlowFixture.lintFinding]), claim)
            }
        }

        let draft = try #require(run())
        await draft.value
        #expect(model.actualCallCount == 1)
        #expect(model.attempt.callsUsed == 1)
        #expect(await counter.current() == 1)

        let firstFollowUp = try #require(run())
        await firstFollowUp.value
        #expect(model.actualCallCount == 2)
        #expect(model.attempt.callsUsed == 2)
        #expect(await counter.current() == 2)

        let secondFollowUp = try #require(run())
        await secondFollowUp.value
        #expect(model.actualCallCount == 3)
        #expect(model.attempt.callsUsed == 3)
        #expect(await counter.current() == 3)
        #expect(model.shownCallCount == 3)
        #expect(model.callsRemaining == 0)
        #expect(model.approval?.callsUsed == 3)

        let overCap = run()
        #expect(overCap == nil)
        #expect(model.actualCallCount == 3)
        #expect(model.attempt.callsUsed == 3)
        #expect(await counter.current() == 3)
        #expect(model.shownCallCount == 3)
    }

    /// Review-2 finding 2: a head change revokes an in-flight claim even with no candidate, and the Accept
    /// button is bound to the live document head rather than the model's original base revision.
    @Test func headChangeInvalidatesHeldDraftAndAcceptButtonUsesLiveHead() async throws {
        let (approval, authorization, executable) = try CriticFlowFixture.approval()
        let model = SceneShotModel(approval: approval)
        let held = HeldSceneDraft(.init(scene: CriticFlowFixture.scene(titleY: 0.6),
                                        findings: [CriticFlowFixture.criticFinding], validation: .init()))
        let pending = try #require(model.runCall(acceptedHead: model.baseRevisionID, authorization: authorization) { claim in
            try #require(claim.consent.consume(for: claim.operation, executable: executable))
            claim.consent.reportSpawned()
            return CriticFlowFixture.reply(await held.fetch(), claim)
        })
        await held.waitForEntry()
        #expect(model.phase == .loading)
        #expect(model.candidate == nil)

        let newHead = UUID()
        #expect(model.discardStale(acceptedHead: newHead).isEmpty)
        #expect(model.failure == .staleHead)
        #expect(model.candidate == nil)
        #expect(model.phase == .empty)
        #expect(model.acceptedHead == newHead)

        await held.release()
        await pending.value
        #expect(model.candidate == nil)
        #expect(model.previewScene == nil)
        #expect(model.acceptedScene == nil)
        #expect(model.failure == .staleHead)
        #expect(model.phase == .empty)

        let (liveApproval, _, _) = try CriticFlowFixture.approval()
        let liveModel = SceneShotModel(approval: liveApproval)
        let scene = CriticFlowFixture.scene(titleY: 0.5)
        _ = try liveModel.present(.init(scene: scene, findings: [CriticFlowFixture.lintFinding], validation: .init()))
        var accepted: [SceneV1] = []
        var focusRestorations = 0
        let staleHead = UUID()
        let staleView = SceneShotView(model: liveModel, language: .en,
                                      acceptedHead: { staleHead },
                                      onAccept: { accepted.append($0) },
                                      onRestoreFocus: { focusRestorations += 1 })
        staleView.acceptScene()
        #expect(accepted.isEmpty)
        #expect(focusRestorations == 1)
        #expect(liveModel.candidate == nil)
        #expect(liveModel.acceptedScene == nil)
        #expect(liveModel.failure == .staleHead)

        let (currentApproval, _, _) = try CriticFlowFixture.approval()
        let currentModel = SceneShotModel(approval: currentApproval)
        _ = try currentModel.present(.init(scene: scene, findings: [CriticFlowFixture.lintFinding], validation: .init()))
        var currentAccepted: [SceneV1] = []
        let currentView = SceneShotView(model: currentModel, language: .en,
                                        acceptedHead: { currentModel.baseRevisionID },
                                        onAccept: { currentAccepted.append($0) })
        currentView.acceptScene()
        #expect(currentAccepted == [scene])
        #expect(currentModel.isAccepting)
        #expect(currentModel.acceptedScene == nil)
        #expect(currentModel.candidate != nil)
        currentModel.finishAcceptance(.committed(scene))
        #expect(currentModel.acceptedScene == scene)
        #expect(currentModel.candidate == nil)
    }

    /// Review-2 finding 3: the batch's local validator disposition gates publication, not Draft's default report.
    @Test func validatorRefusedReplyDoesNotPublishCandidate() async throws {
        let route = try #require(ProviderRoute(provider: .claude, capability: .scene))
        let executable = try #require(ExecutableIdentity.inspect(URL(filePath: "/bin/zsh")))
        let identity = ProviderCLIIdentity(executable: executable, version: "1.2.3")
        let request = SceneApprovalRequest(route: route, identity: identity, shotID: UUID(), baseRevisionID: UUID(),
                                           style: .review, inputs: .init(shotBrief: "Review the Cam Flask."), context: .init())
        let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                  paidFallbackDisabled: true, cliIdentity: identity)
        let batch = SceneApprovalBatch(approving: request)
        let model = SceneShotModel(approval: batch)
        let refusedScene = SceneV1(style: .review, palette: ["#000000"], background: .black,
                                   nodes: [SceneNode(id: "photo", kind: .image, x: 0, y: 0, w: 1, h: 1,
                                                     assetDigest: "sha256:not-admitted")])
        let report = SceneValidator.validate(refusedScene, context: request.context)
        #expect(!report.isPass)
        #expect(report.issues.contains(.init(reason: .badReference, path: "nodes[0].assetDigest")))

        let task = try #require(model.runCall(acceptedHead: model.baseRevisionID, authorization: authorization) { claim in
            try #require(claim.consent.consume(for: claim.operation, executable: executable))
            claim.consent.reportSpawned()
            return (.init(scene: refusedScene), .init(operationID: claim.operation.id, payload: refusedScene.canonicalBytes))
        })
        await task.value
        #expect(model.candidate == nil)
        #expect(model.acceptedScene == nil)
        #expect(model.previewScene == nil)
        #expect(model.phase == .empty)
        #expect(model.failure == .refused(report.issues))
        let repair = try #require(batch.claimCall(shotID: request.shotID, baseRevisionID: request.baseRevisionID,
                                                   authorization: authorization))
        #expect(repair.operation.purpose == .sceneRepair)
        #expect(repair.operation.prompt.contains("badReference"))
        batch.cancel()
    }

    /// Review-2 finding 8: the pane preview uses Media's shot-relative SceneMotion per node, including depth parallax.
    @Test func previewMotionUsesMediaSceneMotionWithDepthAndCX() throws {
        let moving = SceneNode(id: "moving", kind: .ellipse, depth: 1,
                               anim: [SceneAnimationTrack(prop: "cx", keys: [
                                   SceneAnimationKey(t: 0, value: .number(0.2)),
                                   SceneAnimationKey(t: 1, value: .number(0.4)),
                               ], ease: .linear)],
                               cx: 0.2, cy: 0.5, rx: 0.1, ry: 0.1, fill: "#FFFFFF")
        let still = SceneNode(id: "still", kind: .ellipse, depth: 0,
                              cx: 0.3, cy: 0.5, rx: 0.1, ry: 0.1, fill: "#FFFFFF")
        let scene = SceneV1(style: .motion, palette: ["#000000"],
                            nodes: [still, moving],
                            camera: [SceneCameraKeyframe(t: 0, scale: 1, x: 0, y: 0, ease: .linear),
                                     SceneCameraKeyframe(t: 1, scale: 1, x: 1, y: 0, ease: .out)])
        let stillState = ScenePreviewMotion.state(for: still, in: scene, at: 0.5)
        let movingState = ScenePreviewMotion.state(for: moving, in: scene, at: 0.5)
        #expect(stillState.camera == SceneMotion.camera(in: scene, at: 0.5, depth: 0))
        #expect(movingState.camera == SceneMotion.camera(in: scene, at: 0.5, depth: 1))
        #expect(stillState.camera.x == 0)
        #expect(movingState.camera.x == 0.5)
        #expect(abs(movingState.number("cx", fallback: moving.cx ?? 0) - 0.3) < 1e-9)
        #expect(movingState.values == SceneMotion.values(for: moving, at: 0.5, palette: scene.palette))
    }

    /// Review 4 finding 15: the pane applies size-only tracks exactly like the renderer.
    @Test func previewResolvesSizeTracksLikeRenderer() throws {
        let rect = SceneNode(id: "rect", kind: .rect, anim: [
            SceneAnimationTrack(prop: "size", keys: [
                SceneAnimationKey(t: 0, value: .number(0.2)),
                SceneAnimationKey(t: 1, value: .number(0.6)),
            ], ease: .linear),
        ], x: 0.1, y: 0.1, w: 0.2, h: 0.2, fill: "#FFFFFF")
        let ellipse = SceneNode(id: "ellipse", kind: .ellipse, anim: [
            SceneAnimationTrack(prop: "size", keys: [
                SceneAnimationKey(t: 0, value: .number(0.04)),
                SceneAnimationKey(t: 1, value: .number(0.12)),
            ], ease: .linear),
        ], cx: 0.5, cy: 0.5, rx: 0.1, ry: 0.1, fill: "#FFFFFF")
        let grid = SceneNode(id: "grid", kind: .pixelGrid, anim: [
            SceneAnimationTrack(prop: "size", keys: [
                SceneAnimationKey(t: 0, value: .number(0.1)),
                SceneAnimationKey(t: 1, value: .number(0.3)),
            ], ease: .linear),
        ], x: 0.1, y: 0.7, w: 0.1, rows: ["ab", "cd"], colors: ["a": "#FFFFFF", "b": "#000000", "c": "#000000", "d": "#FFFFFF"])
        let scene = SceneV1(style: .motion, nodes: [rect, ellipse, grid])

        for (time, expectedRect, expectedRadius, expectedGrid) in [(0.0, 0.2, 0.04, 0.1), (1.0, 0.6, 0.12, 0.3)] {
            let rectState = ScenePreviewMotion.state(for: rect, in: scene, at: time)
            #expect(abs(try #require(rectState.node.w) - expectedRect) < 1e-9)
            #expect(abs(try #require(rectState.node.h) - expectedRect) < 1e-9)
            let ellipseState = ScenePreviewMotion.state(for: ellipse, in: scene, at: time)
            #expect(abs(try #require(ellipseState.node.rx) - expectedRadius) < 1e-9)
            #expect(abs(try #require(ellipseState.node.ry) - expectedRadius) < 1e-9)
            let gridState = ScenePreviewMotion.state(for: grid, in: scene, at: time)
            #expect(abs(try #require(gridState.node.w) - expectedGrid) < 1e-9)
        }
    }

    /// Review-2 finding 12: a denied/busy spawn burns the one-use consent but does not add a provider call to the pane.
    @Test func deniedOrBusySpawnLeavesCallCountUnchanged() async throws {
        let (approval, authorization, executable) = try CriticFlowFixture.approval()
        let model = SceneShotModel(approval: approval)
        let scene = CriticFlowFixture.scene()
        let storage = FileManager.default.temporaryDirectory.appending(path: "SceneBusy-\(UUID().uuidString)",
                                                                       directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: storage) }
        let admission = storage.appending(path: "ProviderAdmission", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: admission, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let stateFile = admission.appending(path: "state", directoryHint: .notDirectory)
        #expect(FileManager.default.createFile(atPath: stateFile.path, contents: Data("R".utf8)))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stateFile.path)
        let lockFD = open(stateFile.path, O_RDWR)
        #expect(lockFD >= 0)
        defer {
            flock(lockFD, LOCK_UN)
            close(lockFD)
        }
        #expect(flock(lockFD, LOCK_EX | LOCK_NB) == 0)

        let process = ProviderProcess(storage: storage)
        let command = ProcessCommand(executable: executable, arguments: [])
        let task = try #require(model.runCall(acceptedHead: model.baseRevisionID, authorization: authorization) { claim in
            let result = await process.run(claim.operation, consent: claim.consent, command: command)
            switch result {
            case .success:
                return CriticFlowFixture.reply(.init(scene: scene), claim)
            case let .failure(failure):
                throw failure
            }
        })
        await task.value
        #expect(model.failure == .failed)
        #expect(model.actualCallCount == 0)
        #expect(model.attempt.callsUsed == 0)
        #expect(model.approval?.callsUsed == 0)
        let view = SceneShotView(model: model, language: .en)
        #expect(SceneShotView.callsIdentifier == "camstudio.sceneShot.calls")
        #expect(view.callsAccessibilityLabel.contains("0 of 3"))
    }

    /// T052: findings-rich candidate offers the optional revise follow-up inside the approved batch, and an empty
    /// follow-up replaces findings with the visible no-findings state.
    @Test func optionalReviseFollowUpButtonRunsOnlyInsideBatchAndShowsEmptyFindings() async throws {
        let (approval, authorization, executable) = try CriticFlowFixture.approval()
        let model = SceneShotModel(approval: approval)
        let scene = CriticFlowFixture.scene()
        let purposes = SceneCriticPurposeLog()
        let draft = try #require(model.runCall(acceptedHead: model.baseRevisionID, authorization: authorization) { claim in
            purposes.add(claim.operation.purpose)
            try #require(claim.consent.consume(for: claim.operation, executable: executable))
            claim.consent.reportSpawned()
            return CriticFlowFixture.reply(.init(scene: scene, findings: [CriticFlowFixture.lintFinding]), claim)
        })
        await draft.value
        #expect(model.phase == .ready)
        #expect(model.findings == [CriticFlowFixture.lintFinding])
        #expect(model.suggestedFollowUp == .revise)
        #expect(model.canRunFollowUp)
        #expect(model.callsRemaining == 2)

        var followUps = 0
        let view = SceneShotView(model: model, language: .en, onFollowUp: { followUps += 1 })
        #expect(view.followUpAction?.identifier == "camstudio.sceneShot.followUp")
        #expect(view.followUpAction?.accessibilityLabel.contains("Revise scene from lint findings") == true)
        view.startFollowUp()
        #expect(followUps == 1)

        let follow = model.runFollowUp(acceptedHead: model.baseRevisionID, authorization: authorization) { claim in
            purposes.add(claim.operation.purpose)
            try #require(claim.consent.consume(for: claim.operation, executable: executable))
            claim.consent.reportSpawned()
            return CriticFlowFixture.reply(.init(scene: scene, findings: []), claim)
        }
        let followJob = try #require(follow)
        await followJob.value
        #expect(purposes.purposes == [.sceneDraft, .sceneRevise])
        #expect(model.findings.isEmpty)
        #expect(model.suggestedFollowUp == nil)
        #expect(!model.canRunFollowUp)
        #expect(model.callsRemaining == 1)

        let afterView = SceneShotView(model: model, language: .en)
        #expect(afterView.followUpAction == nil)
        #expect(afterView.showsFindingsEmpty)
        #expect(SceneShotView.findingsEmptyIdentifier == "camstudio.sceneShot.findingsEmpty")
        #expect(afterView.findingsEmptyText.contains("No scene findings."))
        #expect(afterView.findingsEmptyAccessibilityLabel.contains("No scene findings"))
    }

    /// T052: a refused draft offers repair inside the same batch, and discarding the candidate cancels the batch
    /// and removes accept/discard/follow-up actions from the pane.
    @Test func refusedDraftOffersRepairFollowUpAndDiscardCancelsBatch() async throws {
        let (approval, authorization, executable) = try CriticFlowFixture.approval()
        let model = SceneShotModel(approval: approval)
        let scene = CriticFlowFixture.scene()
        let purposes = SceneCriticPurposeLog()
        let draft = try #require(model.runCall(acceptedHead: model.baseRevisionID, authorization: authorization) { claim in
            purposes.add(claim.operation.purpose)
            try #require(claim.consent.consume(for: claim.operation, executable: executable))
            claim.consent.reportSpawned()
            return (.init(scene: scene, findings: [CriticFlowFixture.lintFinding]),
                    ProviderSceneReply(operationID: claim.operation.id, payload: Data(#"{"version":2}"#.utf8)))
        })
        await draft.value
        #expect(model.candidate == nil)
        guard case .refused = model.failure else {
            Issue.record("Expected a refused failure state")
            return
        }
        #expect(model.findings == [CriticFlowFixture.lintFinding])
        #expect(model.suggestedFollowUp == .repair)
        #expect(model.canRunFollowUp)
        #expect(model.callsRemaining == 2)

        var followUps = 0
        let view = SceneShotView(model: model, language: .en, onFollowUp: { followUps += 1 })
        #expect(view.followUpAction?.identifier == "camstudio.sceneShot.followUp")
        #expect(view.followUpAction?.accessibilityLabel.contains("Repair scene with the approved batch") == true)
        view.startFollowUp()
        #expect(followUps == 1)

        let follow = model.runFollowUp(acceptedHead: model.baseRevisionID, authorization: authorization) { claim in
            purposes.add(claim.operation.purpose)
            try #require(claim.consent.consume(for: claim.operation, executable: executable))
            claim.consent.reportSpawned()
            return CriticFlowFixture.reply(.init(scene: scene, findings: [CriticFlowFixture.criticFinding]), claim)
        }
        let followJob = try #require(follow)
        await followJob.value
        #expect(purposes.purposes == [.sceneDraft, .sceneRepair])
        #expect(model.failure == nil)
        #expect(model.candidate != nil)
        #expect(model.suggestedFollowUp == nil)
        #expect(!model.canRunFollowUp)

        view.discardScene()
        #expect(model.candidate == nil)
        #expect(model.findings.isEmpty)
        #expect(model.failure == nil)
        #expect(model.phase == .empty)
        #expect(approval.isClosed)
        #expect(!model.canRunFollowUp)
        let afterView = SceneShotView(model: model, language: .en)
        #expect(afterView.followUpAction == nil)
        #expect(afterView.acceptAction == nil)
        #expect(afterView.discardAction == nil)
    }
}

private final class SceneCriticPurposeLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [ProviderPurpose] = []

    func add(_ purpose: ProviderPurpose) {
        lock.lock(); values.append(purpose); lock.unlock()
    }

    var purposes: [ProviderPurpose] {
        lock.lock(); defer { lock.unlock() }
        return values
    }
}
