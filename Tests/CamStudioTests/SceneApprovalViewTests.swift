import CamKit
import CoreGraphics
import Foundation
import StudioCore
import StudioProject
import Testing
@testable import CamStudio

@MainActor private struct ApprovalViewFixture {
    let package: ProjectPackage
    let document: StudioDocument
    let episode: Episode
    let shot: Shot
    let target: Target
    let scene: SceneV1
    let candidate: SceneCandidate
    let factID: UUID

    static func make(languages: [EditionLanguage] = [.en, .vi]) async throws -> Self {
        let package = try exportFixturePackage(languages: languages)
        let episode = try #require(package.episodes.values.first)
        let shot = try #require(episode.shots.first)
        let head = try #require(package.graph.revisions.first { $0.id == package.graph.project.headRevisionID })
        let canon = try #require(package.canon.first { $0.id == episode.canonRevisionID })
        let approved = try canon.approved(assets: package.graph.assets)
        let factID = try #require(episode.brief.facts.first?.id)
        let scene = SceneV1(style: .review, palette: ["#203040", "#FFFFFF"], nodes: [
            .init(id: "backdrop", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#203040"),
            .init(id: "title", kind: .text, x: 0.5, y: 0.4, slot: .productName,
                  size: 0.08, color: "#FFFFFF", align: .center, weight: .bold),
            .init(id: "fact", kind: .text, x: 0.5, y: 0.58, slot: .fact(factID.uuidString),
                  size: 0.05, color: "#FFFFFF", align: .center),
        ])
        let validationContext = episode.sceneValidationContext(approvedFacts: approved.productFacts,
                                                               assets: package.graph.assets,
                                                               characters: approved.characters,
                                                               releasedStyles: [.review])
        let candidate = try SceneCandidate.validate(scene.canonicalBytes, context: validationContext)
        let target = Target(projectID: package.graph.project.id, episodeID: episode.id, shotID: shot.id,
                            baseRevisionID: head.id, saveToken: package.graph.project.saveToken)
        let document = StudioDocument(package: package)
        return Self(package: package, document: document, episode: episode, shot: shot, target: target,
                    scene: scene, candidate: candidate, factID: factID)
    }

    func context(findings: [Finding] = [], isNoChange: Bool = false) -> SceneApprovalReviewContext {
        SceneApprovalReviewContext(requestID: UUID(), physicalPackagePath: "/private/tmp/AgentRequest.camstudio",
                                   target: target, candidate: candidate, findings: findings, isNoChange: isNoChange)
    }
}

private final class DecisionRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _decisions: [SceneApprovalReviewDecision] = []
    var decisions: [SceneApprovalReviewDecision] { lock.withLock { _decisions } }
    func append(_ decision: SceneApprovalReviewDecision) { lock.withLock { _decisions.append(decision) } }
}

private func previewPixels(_ image: CGImage) throws -> Data {
    try #require(image.dataProvider?.data as Data?)
}

@Suite(.serialized) @MainActor struct SceneApprovalViewTests {
    @Test func appPreviewRendersImmutableCandidateAtPinnedTimeAndNamedEdition() async throws {
        let fixture = try await ApprovalViewFixture.make()
        let context = fixture.context()
        let enRecorder = DecisionRecorder()
        let enModel = SceneApprovalModel(context: context, language: .en, document: fixture.document,
                                         deadline: .seconds(5), onDecision: { enRecorder.append($0) })
        #expect(enModel.phase == .preparingPreview)
        #expect(!enModel.canApprove)
        await enModel.preparePreview()
        #expect(enModel.phase == .ready)
        let enPreview = try #require(enModel.preview)
        #expect(enPreview.image.width == 1080 && enPreview.image.height == 1920)
        #expect(enPreview.time == 0.5)
        #expect(enPreview.frame == 150)
        #expect(enPreview.language == .en)
        #expect(enPreview.sceneDigest == context.candidate.sceneDigest)
        #expect(enPreview.target == context.target)
        #expect(enModel.canApprove)

        let viModel = SceneApprovalModel(context: context, language: .vi, document: fixture.document,
                                         deadline: .seconds(5), onDecision: { _ in })
        await viModel.preparePreview()
        let viPreview = try #require(viModel.preview)
        #expect(viPreview.language == .vi)
        #expect(try previewPixels(enPreview.image) != previewPixels(viPreview.image))
        #expect(Asset.sha256(of: try previewPixels(viPreview.image)) == Asset.sha256(of: try previewPixels(viPreview.image)))
    }

    @Test func previewRefusesUnavailableEditionAndStaleTargetWithoutApproval() async throws {
        let singleLanguage = try await ApprovalViewFixture.make(languages: [.en])
        let missingEdition = SceneApprovalModel(context: singleLanguage.context(), language: .vi,
                                                document: singleLanguage.document, deadline: .seconds(5),
                                                onDecision: { _ in })
        await missingEdition.preparePreview()
        #expect(missingEdition.phase == .previewFailed(.editionUnavailable))
        #expect(missingEdition.preview == nil)
        #expect(!missingEdition.canApprove)

        let fixture = try await ApprovalViewFixture.make()
        let context = fixture.context()
        try fixture.document.accept(appendingRevision(to: fixture.package), undoManager: UndoManager())
        let stale = SceneApprovalModel(context: context, language: .en, document: fixture.document,
                                       deadline: .seconds(5), onDecision: { _ in })
        await stale.preparePreview()
        #expect(stale.phase == .previewFailed(.staleTarget))
        #expect(stale.preview == nil)
        #expect(!stale.canApprove)
    }

    @Test func previewPreparationIsBoundedAndFailureKeepsOnlyDeclineAvailable() async throws {
        let fixture = try await ApprovalViewFixture.make()
        let context = fixture.context()
        let sourceLoader: SceneApprovalModel.SourceLoader = { _ in
            try await Task.sleep(for: .seconds(5))
            throw SceneApprovalPreviewIssue.staleTarget
        }
        let model = SceneApprovalModel(context: context, language: .en, sourceLoader: sourceLoader,
                                       renderer: SceneApprovalPreview.render, deadline: .milliseconds(80),
                                       onDecision: { _ in })
        await model.preparePreview()
        #expect(model.phase == .expired)
        #expect(model.preview == nil)
        #expect(!model.canApprove)
        let view = SceneApprovalView(model: model)
        #expect(view.approveAction == nil)
        #expect(view.declineAction != nil)
        #expect(view.previewStatusText == "Review expired. Decline this request and try again.")

        let failing = SceneApprovalModel(context: context, language: .en, sourceLoader: { _ in
            throw SceneApprovalPreviewIssue.invalidCandidate
        }, renderer: SceneApprovalPreview.render, deadline: .seconds(1), onDecision: { _ in })
        await failing.preparePreview()
        #expect(failing.phase == .previewFailed(.invalidCandidate))
        #expect(!failing.canApprove)
        #expect(SceneApprovalView(model: failing).approveAction == nil)
        #expect(SceneApprovalView(model: failing).previewStatusText ==
                "The app could not prepare a preview for this candidate. Approval is unavailable.")
    }

    @Test func viewShowsExactScopeNoOpWordingAndFindingsInEnglishAndVietnamese() async throws {
        let fixture = try await ApprovalViewFixture.make()
        let finding = Finding(source: .lint, kind: .textOverflow, nodeID: "title",
                              text: .init(en: "Title may overflow.", vi: "Tiêu đề có thể bị tràn."))
        let context = fixture.context(findings: [finding])
        let model = SceneApprovalModel(context: context, language: .en, document: fixture.document,
                                       deadline: .seconds(5), onDecision: { _ in })
        await model.preparePreview()
        let view = SceneApprovalView(model: model)

        CamLanguage.$override.withValue(false) {
            #expect(view.headerTitle == "Approve scene change?")
            #expect(view.scopeTitle == "Exact target")
            #expect(view.scopeRows.map(\.label) == ["Project", "Episode", "Shot", "Package path"])
            #expect(view.scopeRows[0].value == fixture.target.projectID.uuidString)
            #expect(view.scopeRows[1].value == fixture.target.episodeID.uuidString)
            #expect(view.scopeRows[2].value == fixture.target.shotID?.uuidString)
            #expect(view.scopeRows[3].value == "/private/tmp/AgentRequest.camstudio")
            #expect(view.scopeSummary == "One shot only")
            #expect(view.scopeDetail == "Approving changes only the selected shot. Other shots, episodes, projects and exports stay unchanged.")
            #expect(view.effectLabel == "Effect")
            #expect(view.effectValue == "Replaces only the selected shot with the proposed scene.")
            #expect(view.noOpText == nil)
            #expect(view.previewStatusText == nil)
            #expect(view.previewAccessibilityLabel == SceneDescription.describe(fixture.scene)[.en])
            #expect(view.previewAccessibilityHint == "App-rendered preview of the proposed scene at time 0.5")
            #expect(view.findingRows.count == 1)
            #expect(view.findingRows[0].text == "Title may overflow.")
            #expect(view.findingRows[0].accessibilityLabel == "Lint finding on title: Title may overflow.")
            #expect(view.approveAction?.identifier == "camstudio.sceneApproval.approve")
            #expect(view.approveAction?.title == "Approve Once")
            #expect(view.approveAction?.accessibilityLabel == "Approve scene change once")
            #expect(view.declineAction?.identifier == "camstudio.sceneApproval.decline")
            #expect(view.declineAction?.title == "Decline")
            #expect(view.declineAction?.accessibilityLabel == "Decline scene change")
        }
        CamLanguage.$override.withValue(true) {
            #expect(view.headerTitle == "Duyệt thay đổi cảnh?")
            #expect(view.scopeTitle == "Mục tiêu chính xác")
            #expect(view.scopeRows.map(\.label) == ["Dự án", "Tập", "Cảnh quay", "Đường dẫn gói"])
            #expect(view.scopeSummary == "Chỉ một cảnh quay")
            #expect(view.scopeDetail == "Duyệt chỉ thay đổi cảnh quay đã chọn. Các cảnh quay, tập, dự án và xuất khác giữ nguyên.")
            #expect(view.effectLabel == "Hiệu lực")
            #expect(view.effectValue == "Chỉ thay thế cảnh quay đã chọn bằng cảnh được đề xuất.")
            let viView = SceneApprovalView(model: SceneApprovalModel(context: context, language: .vi,
                document: fixture.document, deadline: .seconds(5), onDecision: { _ in }))
            #expect(viView.findingRows[0].text == "Tiêu đề có thể bị tràn.")
            #expect(viView.findingRows[0].accessibilityLabel == "Phát hiện kiểm tra tự động tại title: Tiêu đề có thể bị tràn.")
            #expect(view.approveAction?.title == "Duyệt một lần")
            #expect(view.approveAction?.accessibilityLabel == "Duyệt thay đổi cảnh này một lần")
            #expect(view.declineAction?.title == "Từ chối")
            #expect(view.declineAction?.accessibilityLabel == "Từ chối thay đổi cảnh")
        }

        let noChange = SceneApprovalModel(context: fixture.context(isNoChange: true), language: .en,
                                          document: fixture.document, deadline: .seconds(5), onDecision: { _ in })
        await noChange.preparePreview()
        let noChangeView = SceneApprovalView(model: noChange)
        CamLanguage.$override.withValue(false) {
            #expect(noChangeView.effectValue == "This scene is already accepted. Nothing changed.")
            #expect(noChangeView.noOpText == "This scene is already accepted. Nothing changed.")
            #expect(noChangeView.approveAction != nil)
        }
        CamLanguage.$override.withValue(true) {
            #expect(noChangeView.effectValue == "Cảnh này đã được chấp nhận. Không có gì thay đổi.")
            #expect(noChangeView.noOpText == "Cảnh này đã được chấp nhận. Không có gì thay đổi.")
        }

        let clean = SceneApprovalModel(context: fixture.context(), language: .en, document: fixture.document,
                                       deadline: .seconds(5), onDecision: { _ in })
        await clean.preparePreview()
        let cleanView = SceneApprovalView(model: clean)
        #expect(cleanView.findingRows.isEmpty)
        #expect(cleanView.findingsEmptyText == "No scene findings.")
        #expect(cleanView.findingsEmptyAccessibilityLabel == "No scene findings")
    }

    @Test func oneTimeApproveDeclineDismissAndCancellationAreGuarded() async throws {
        let fixture = try await ApprovalViewFixture.make()
        let recorder = DecisionRecorder()
        let model = SceneApprovalModel(context: fixture.context(), language: .en, document: fixture.document,
                                       deadline: .seconds(5), onDecision: { recorder.append($0) })
        // Approval is unavailable before the app-owned preview is ready.
        model.approveOnce()
        #expect(recorder.decisions.isEmpty)
        #expect(model.decision == nil)

        let prepare = Task { await model.preparePreview() }
        model.decline()
        await prepare.value
        #expect(model.decision == .decline)
        #expect(recorder.decisions == [.decline])
        #expect(model.phase != .ready)
        model.decline()
        model.dismiss()
        model.approveOnce()
        #expect(recorder.decisions == [.decline])
        let declinedView = SceneApprovalView(model: model)
        #expect(declinedView.approveAction == nil)
        #expect(declinedView.declineAction == nil)

        let approvedRecorder = DecisionRecorder()
        let approved = SceneApprovalModel(context: fixture.context(), language: .en, document: fixture.document,
                                          deadline: .seconds(5), onDecision: { approvedRecorder.append($0) })
        await approved.preparePreview()
        #expect(approved.canApprove)
        approved.approveOnce()
        #expect(approved.decision == .approveOnce)
        #expect(approvedRecorder.decisions == [.approveOnce])
        approved.approveOnce()
        approved.decline()
        approved.dismiss()
        #expect(approvedRecorder.decisions == [.approveOnce])
        #expect(SceneApprovalView(model: approved).approveAction == nil)
        #expect(SceneApprovalView(model: approved).declineAction == nil)

        let dismissRecorder = DecisionRecorder()
        let dismissed = SceneApprovalModel(context: fixture.context(), language: .en, document: fixture.document,
                                           deadline: .seconds(5), onDecision: { dismissRecorder.append($0) })
        await dismissed.preparePreview()
        dismissed.dismiss()
        #expect(dismissed.decision == .decline)
        #expect(dismissRecorder.decisions == [.decline])
    }
}
