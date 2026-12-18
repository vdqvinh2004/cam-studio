import Foundation
import StudioCore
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

@Suite @MainActor struct SceneCriticFlowTests {
    @Test func findingsListShowsEachFindingAndAccessibleDescription() throws {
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

        _ = SceneShotView(model: model, language: .en)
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

        _ = try model.present(.init(scene: scene, findings: [CriticFlowFixture.criticFinding], validation: .init()))
        #expect(model.candidate != nil)
        #expect(throws: Candidate.Failure.staleBase) {
            _ = try model.accept(acceptedHead: newHead)
        }
        #expect(model.candidate == nil)
        #expect(model.previewScene == model.acceptedScene)
        #expect(model.acceptedScene == nil)
        #expect(model.findings.isEmpty)
        #expect(model.phase == .empty)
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
            return CriticFlowFixture.reply(await held.fetch(), claim)
        })
        await held.waitForEntry()
        #expect(model.phase == .loading)
        #expect(model.actualCallCount == 2)

        model.cancel()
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
}
