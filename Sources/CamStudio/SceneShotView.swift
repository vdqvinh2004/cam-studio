import Accessibility
import CamKit
import Foundation
import StudioCore
import StudioMedia
import StudioProviders
import SwiftUI

/// Plain EN/VI reason and recovery text for every closed scene refusal reason.
extension SceneRefusalReason {
    var reasonText: LocalizedText { SceneLocalization.localized(reasonKey) }
    var recoveryText: LocalizedText { SceneLocalization.localized(recoveryKey) }

    private var reasonKey: String {
        switch self {
        case .unsupportedVersion: "This scene uses a version CamStudio does not support."
        case .unknownKey: "This scene contains a field CamStudio does not recognize."
        case .unknownKind: "This scene contains an element or effect CamStudio does not recognize."
        case .badNumber: "This scene contains a number that is not valid."
        case .outOfRange: "A value in this scene is outside the allowed range."
        case .badColor: "This scene contains a colour CamStudio cannot use."
        case .duplicateID: "Two elements in this scene share the same identifier."
        case .badReference: "This scene refers to a photo, character, pose, expression, text slot or palette colour that is not available."
        case .textSource: "This scene tries to supply its own text instead of using approved slots."
        case .tooManyNodes: "This scene has more elements than the limit allows."
        case .pathTooLong: "A shape path in this scene has too many commands."
        case .tooManyPoints: "This scene has more points than the limit allows."
        case .gridTooLarge: "A pixel grid in this scene is larger than the limit allows."
        case .tooManyParticles: "This scene has more particles than the limit allows."
        case .tooManyEffects: "This scene uses more effects than the limit allows."
        case .sceneTooLarge: "This scene is larger than the size limit allows."
        case .textTooLong: "A resolved text line in this scene is longer than the limit allows."
        case .badKeyframe: "A motion or camera keyframe in this scene is not valid."
        case .costOverBudget: "This scene is too expensive to draw within the preview budget."
        case .deadlineExceeded: "Drawing this scene took longer than the allowed time and was stopped."
        case .styleNotReleased: "This scene style is not available for generation yet."
        }
    }

    private var recoveryKey: String {
        switch self {
        case .unsupportedVersion: "Generate a new scene with the current supported version."
        case .unknownKey: "Generate a new scene and remove any extra fields."
        case .unknownKind: "Generate a new scene using only supported elements and effects."
        case .badNumber: "Generate a new scene with finite numbers within the allowed range."
        case .outOfRange: "Generate a new scene with values inside the allowed bounds."
        case .badColor: "Generate a new scene using hex colours or valid palette references."
        case .duplicateID: "Generate a new scene with a unique identifier for every element."
        case .badReference: "Generate a new scene using only approved characters, admitted assets and available slots."
        case .textSource: "Generate a new scene that uses only the supported text slots."
        case .tooManyNodes: "Generate a simpler scene with fewer elements."
        case .pathTooLong: "Generate a new scene with simpler paths."
        case .tooManyPoints: "Generate a new scene with fewer points and simpler shapes."
        case .gridTooLarge: "Generate a new scene with a smaller pixel grid."
        case .tooManyParticles: "Generate a new scene with fewer particles."
        case .tooManyEffects: "Generate a new scene with fewer effects."
        case .sceneTooLarge: "Generate a simpler scene with fewer elements or shorter paths."
        case .textTooLong: "Shorten the approved text for this shot, then generate the scene again."
        case .badKeyframe: "Generate a new scene with valid keyframe times, scales and positions."
        case .costOverBudget: "Generate a simpler scene with fewer elements, particles or effects."
        case .deadlineExceeded: "Generate a simpler scene and try again."
        case .styleNotReleased: "Choose a released scene style and generate again."
        }
    }
}

/// A visible failure state for a shot: a refused candidate, a failed or cancelled call, or a stale result.
enum SceneFailure: Equatable, Sendable {
    case refused([ValidationReport.Issue])
    case failed
    case blocked
    case cancelled
    case staleHead
    case noChange
    case storedValidationMismatch

    var issues: [ValidationReport.Issue] {
        if case let .refused(issues) = self { return issues }
        return []
    }

    var isRefused: Bool {
        if case .refused = self { return true }
        return false
    }

    private var uniqueReasons: [SceneRefusalReason] {
        var seen = Set<SceneRefusalReason>()
        return issues.map(\.reason).filter { seen.insert($0).inserted }
    }

    var reasonText: LocalizedText {
        switch self {
        case .refused:
            let reasons = uniqueReasons
            guard !reasons.isEmpty else { return SceneLocalization.localized("This scene did not pass validation.") }
            return LocalizedText(en: reasons.map { $0.reasonText.en }.joined(separator: "\n"),
                                 vi: reasons.map { $0.reasonText.vi }.joined(separator: "\n"))
        case .failed:
            return SceneLocalization.localized("The scene could not be generated. The shot is unchanged.")
        case .blocked:
            return SceneLocalization.localized("Provider completion could not be verified. Requests remain blocked until ownership is resolved.")
        case .cancelled:
            return SceneLocalization.localized("Scene generation was cancelled. The shot is unchanged.")
        case .staleHead:
            return SceneLocalization.localized("The project changed before this result could be applied, so the candidate was discarded.")
        case .noChange:
            return SceneLocalization.localized("This scene is already accepted. Nothing changed.")
        case .storedValidationMismatch:
            return SceneLocalization.localized("This shot’s saved validation does not match the scene.")
        }
    }

    var recoveryText: LocalizedText {
        switch self {
        case .refused:
            let reasons = uniqueReasons
            guard !reasons.isEmpty else { return SceneLocalization.localized("Generate this scene again.") }
            return LocalizedText(en: reasons.map { $0.recoveryText.en }.joined(separator: "\n"),
                                 vi: reasons.map { $0.recoveryText.vi }.joined(separator: "\n"))
        case .failed:
            return SceneLocalization.localized("Check the provider route in Settings > Providers, then try again.")
        case .blocked:
            return SceneLocalization.localized("Check for Stuck Request to verify that the old provider process has stopped.")
        case .cancelled:
            return SceneLocalization.localized("Start a new scene request when you are ready.")
        case .staleHead:
            return SceneLocalization.localized("Generate this scene again from the current project revision.")
        case .noChange:
            return LocalizedText(en: "", vi: "")
        case .storedValidationMismatch:
            return SceneLocalization.localized("Generate this scene again from the current project revision.")
        }
    }
}

extension SceneShotIssue {
    func reasonText(_ language: EditionLanguage) -> String {
        switch self {
        case .invalid(let report): return SceneFailure.refused(report.issues).reasonText[language]
        case .storedValidationMismatch: return SceneFailure.storedValidationMismatch.reasonText[language]
        case .unclearedScenePhoto: return SceneLocalization.text("This scene uses a photo without export rights.", language: language)
        }
    }

    func recoveryText(_ language: EditionLanguage) -> String {
        switch self {
        case .invalid(let report): return SceneFailure.refused(report.issues).recoveryText[language]
        case .storedValidationMismatch: return SceneFailure.storedValidationMismatch.recoveryText[language]
        case .unclearedScenePhoto:
            return SceneLocalization.text("Clear the photo rights or replace the photo in this scene, then try again.",
                                          language: language)
        }
    }
}

private enum SceneLocalization {
    static func localized(_ key: String) -> LocalizedText {
        LocalizedText(en: CamLanguage.text(key, bundle: .module, vietnamese: false),
                      vi: CamLanguage.text(key, bundle: .module, vietnamese: true))
    }

    static func text(_ key: String, language: EditionLanguage) -> String {
        CamLanguage.text(key, bundle: .module, vietnamese: language == .vi)
    }
}

/// One scene shot pane model: an empty or loading pane, a candidate preview with findings,
/// one-call-at-a-time runs against the approved batch, and stale-head acceptance rules.
@MainActor @Observable final class SceneShotModel {
    enum Phase: Equatable { case empty, loading, ready }

    enum Issue: Error, Equatable {
        case noCandidate, replyMismatch
    }

    struct Draft: Equatable, Sendable {
        let scene: SceneV1
        let findings: [Finding]
        let validation: ValidationReport

        init(scene: SceneV1, findings: [Finding] = [], validation: ValidationReport = .init()) {
            self.scene = scene
            self.findings = findings
            self.validation = validation
        }
    }

    private struct Snapshot: Sendable {
        let previewScene: SceneV1?
        let acceptedScene: SceneV1?
        let findings: [Finding]
        let candidate: Candidate?
        let phase: Phase
    }

    let shotID: UUID
    let baseRevisionID: UUID
    let style: SceneStyle
    let approval: SceneApprovalBatch?
    private(set) var acceptedHead: UUID
    private(set) var attempt: SceneAttempt
    private(set) var phase: Phase = .empty
    private(set) var previewScene: SceneV1?
    private(set) var acceptedScene: SceneV1?
    private(set) var findings: [Finding] = []
    private(set) var candidate: Candidate?
    private(set) var stuckCheckResult: ProviderAdmissionRecovery?
    private(set) var failure: SceneFailure?
    private(set) var acceptanceTicket: UUID?
    var isAccepting: Bool { acceptanceTicket != nil }
    @ObservationIgnored private var acceptanceCanceller: (() -> Void)?
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var activeTicket: UUID?
    @ObservationIgnored private var activeSnapshot: Snapshot?

    init(approval: SceneApprovalBatch, acceptedScene: SceneV1? = nil) {
        let request = approval.request
        let sceneStyle = SceneStyle(rawValue: request.style.rawValue) ?? .review
        shotID = request.shotID
        baseRevisionID = request.baseRevisionID
        acceptedHead = request.baseRevisionID
        style = sceneStyle
        self.approval = approval
        attempt = SceneAttempt(requestID: request.id, baseRevisionID: request.baseRevisionID,
                               shotID: request.shotID, style: sceneStyle)
        self.acceptedScene = acceptedScene
        previewScene = acceptedScene
        phase = acceptedScene == nil ? .empty : .ready
    }

    init(shotID: UUID, baseRevisionID: UUID, style: SceneStyle, acceptedScene: SceneV1? = nil) {
        self.shotID = shotID
        self.baseRevisionID = baseRevisionID
        acceptedHead = baseRevisionID
        self.style = style
        approval = nil
        attempt = SceneAttempt(requestID: UUID(), baseRevisionID: baseRevisionID, shotID: shotID, style: style)
        self.acceptedScene = acceptedScene
        previewScene = acceptedScene
        phase = acceptedScene == nil ? .empty : .ready
    }

    var shownCallCount: Int { approval == nil ? attempt.callCap : SceneApprovalBatch.callCap }
    var actualCallCount: Int { approval?.callsUsed ?? attempt.callsUsed }
    var callsRemaining: Int { approval?.callsRemaining ?? shownCallCount }
    var suggestedFollowUp: SceneFollowUpKind? { approval?.nextFollowUp }
    /// An optional repair (after a refused draft) or revise (after lint findings) stays inside the approved batch.
    var canRunFollowUp: Bool {
        guard phase != .loading, !isAccepting, !attempt.isTerminal, callsRemaining > 0,
              let approval, !approval.isClosed, approval.nextFollowUp != nil else { return false }
        return candidate != nil || failure?.isRefused == true
    }

    func description(_ language: EditionLanguage) -> String {
        guard let previewScene else { return "" }
        return SceneDescription.describe(previewScene)[language]
    }

    @discardableResult
    func present(_ draft: Draft) throws -> Candidate? {
        guard acceptedHead == baseRevisionID else {
            candidate = nil
            previewScene = acceptedScene
            findings = []
            phase = acceptedScene == nil ? .empty : .ready
            failure = .staleHead
            approval?.cancel()
            return nil
        }
        findings = draft.findings
        guard draft.validation.isPass else {
            candidate = nil
            previewScene = acceptedScene
            phase = acceptedScene == nil ? .empty : .ready
            failure = .refused(draft.validation.issues)
            return nil
        }
        let next = try Candidate(shotID: shotID, baseRevisionID: baseRevisionID,
                                 scene: draft.scene, validation: draft.validation)
        candidate = next
        previewScene = draft.scene
        phase = .ready
        failure = nil
        return next
    }

    @discardableResult
    func discard() -> Candidate? {
        let discarded = candidate
        approval?.cancel()
        candidate = nil
        previewScene = acceptedScene
        findings = []
        phase = acceptedScene == nil ? .empty : .ready
        failure = nil
        return discarded
    }

    /// Validates the candidate against the live head and enters a pending acceptance without replacing the
    /// accepted picture; the pane changes only when the render and document commit report their outcome.
    func beginAcceptance(acceptedHead: UUID) throws -> SceneV1 {
        guard let candidate, phase != .loading, !isAccepting else { throw Issue.noCandidate }
        guard acceptedHead == baseRevisionID, acceptedHead == self.acceptedHead else {
            if acceptedHead != baseRevisionID { self.acceptedHead = acceptedHead }
            self.candidate = nil
            previewScene = acceptedScene
            findings = []
            phase = acceptedScene == nil ? .empty : .ready
            failure = .staleHead
            approval?.cancel()
            if !attempt.isTerminal { try? attempt.finish(.cancelled) }
            throw Candidate.Failure.staleBase
        }
        let scene = try candidate.accept(acceptedHead: acceptedHead)
        let ticket = UUID()
        acceptanceTicket = ticket
        previewScene = acceptedScene
        failure = nil
        return scene
    }

    func bindAcceptanceCancellation(for ticket: UUID, _ cancel: @escaping () -> Void) -> Bool {
        guard acceptanceTicket == ticket, acceptanceCanceller == nil else { return false }
        acceptanceCanceller = cancel
        return true
    }

    func finishAcceptance(_ outcome: ReviewSession.SceneAcceptanceOutcome, ticket: UUID? = nil) {
        guard isAccepting, ticket == nil || acceptanceTicket == ticket else { return }
        acceptanceTicket = nil
        acceptanceCanceller = nil
        approval?.cancel()
        candidate = nil
        findings = []
        if case let .committed(scene) = outcome { acceptedScene = scene }
        previewScene = acceptedScene
        phase = acceptedScene == nil ? .empty : .ready
        failure = switch outcome {
        case .committed: nil
        case .noChange: .noChange
        case .stale: .staleHead
        case .failed: .failed
        case .cancelled: .cancelled
        }
        if !attempt.isTerminal {
            switch outcome {
            case .committed, .noChange: try? attempt.finish(.candidate)
            case .failed: try? attempt.finish(.failed)
            case .stale, .cancelled: try? attempt.finish(.cancelled)
            }
        }
    }

    /// Cancels an in-flight acceptance through the owner that started it before restoring the accepted picture.
    func cancelAcceptance() {
        guard isAccepting, let ticket = acceptanceTicket else { return }
        if let cancel = acceptanceCanceller {
            cancel()
        } else {
            finishAcceptance(.cancelled, ticket: ticket)
        }
    }

    func accept(acceptedHead: UUID) throws -> SceneV1 {
        let scene = try beginAcceptance(acceptedHead: acceptedHead)
        finishAcceptance(.committed(scene))
        return scene
    }

    /// A head change revokes the active candidate and any in-flight claim; a late reply cannot be published.
    @discardableResult
    func discardStale(acceptedHead: UUID) -> [Candidate] {
        guard acceptedHead != baseRevisionID else { return [] }
        self.acceptedHead = acceptedHead
        let discarded = candidate.map { [$0] } ?? []
        approval?.cancel()
        if phase == .loading || activeTicket != nil {
            runTask?.cancel()
            runTask = nil
            activeTicket = nil
            let snapshot = activeSnapshot
            activeSnapshot = nil
            if let snapshot { restore(snapshot) }
            if !attempt.isTerminal { try? attempt.finish(.cancelled) }
        }
        self.candidate = nil
        previewScene = acceptedScene
        findings = []
        phase = acceptedScene == nil ? .empty : .ready
        failure = .staleHead
        return discarded
    }

    /// Claims one call against the shown batch and the attempt cap, then awaits the provider operation.
    /// A cancelled or superseded result is dropped and the previous preview/findings are restored.
    @discardableResult
    func runCall(acceptedHead: UUID, authorization: ProviderAuthorization,
                 operation: @escaping @Sendable (SceneApprovalBatch.Claim) async throws -> (Draft, ProviderSceneReply)) -> Task<Void, Never>? {
        guard phase != .loading, !attempt.isTerminal, let approval,
              let claim = approval.claimCall(shotID: shotID, baseRevisionID: acceptedHead, authorization: authorization) else { return nil }
        failure = nil
        stuckCheckResult = nil
        let ticket = claim.operation.id
        let snapshot = Snapshot(previewScene: previewScene, acceptedScene: acceptedScene,
                                findings: findings, candidate: candidate, phase: phase)
        activeTicket = ticket
        activeSnapshot = snapshot
        phase = .loading
        // Start off the main actor so busy UI work cannot hold an unused, expiring claim.
        let task = Task.detached { [weak self] in
            let result: Result<(Draft, ProviderSceneReply), any Error>
            do { result = .success(try await operation(claim)) }
            catch { result = .failure(error) }
            await self?.completeCall(ticket: ticket, snapshot: snapshot, result: result)

        }
        runTask = task
        return task
    }

    func recordStuckCheck(_ result: ProviderAdmissionRecovery) {
        guard failure == .blocked else { return }
        stuckCheckResult = result
        if result == .clear || result == .recovered { failure = nil }
    }

    /// Runs the optional repair/revise call only when the batch still offers one inside its three-call cap.
    @discardableResult
    func runFollowUp(acceptedHead: UUID, authorization: ProviderAuthorization,
                     operation: @escaping @Sendable (SceneApprovalBatch.Claim) async throws -> (Draft, ProviderSceneReply)) -> Task<Void, Never>? {
        guard canRunFollowUp else { return nil }
        return runCall(acceptedHead: acceptedHead, authorization: authorization, operation: operation)
    }

    private func completeCall(ticket: UUID, snapshot: Snapshot, result: Result<(Draft, ProviderSceneReply), any Error>) {
        guard activeTicket == ticket, let approval else { return }
        activeTicket = nil
        activeSnapshot = nil
        runTask = nil
        syncCallCount()
        do {
            try Task.checkCancellation()
            guard acceptedHead == baseRevisionID else {
                approval.cancel()
                restore(snapshot)
                failure = .staleHead
                if !attempt.isTerminal { try? attempt.finish(.cancelled) }
                return
            }
            let (draft, reply) = try result.get()
            guard let disposition = approval.recordReply(reply, lint: draft.findings) else { throw Issue.replyMismatch }
            guard disposition.validation.isPass else {
                restore(snapshot)
                findings = draft.findings
                failure = .refused(disposition.validation.issues)
                return
            }
            guard let scene = disposition.scene, scene == draft.scene else { throw Issue.replyMismatch }
            _ = try present(Draft(scene: scene, findings: draft.findings, validation: disposition.validation))
        } catch {
            approval.cancel()
            restore(snapshot)
            switch error {
            case is CancellationError: failure = .cancelled
            case let provider as ProviderFailure where provider.isOwnershipBlocked: failure = .blocked
            case let decode as SceneDecodeError: failure = .refused([.init(reason: decode.reason, path: decode.path)])
            default: failure = .failed
            }
            if !attempt.isTerminal { try? attempt.finish(error is CancellationError ? .cancelled : .failed) }
        }
    }

    func cancel() {
        approval?.cancel()
        guard phase == .loading else { return }
        syncCallCount()
        runTask?.cancel()
        runTask = nil
        activeTicket = nil
        let snapshot = activeSnapshot
        activeSnapshot = nil
        if let snapshot { restore(snapshot) }
        failure = .cancelled
        if !attempt.isTerminal { try? attempt.finish(.cancelled) }
    }

    private func syncCallCount() {
        guard let approval else { return }
        for _ in attempt.callsUsed..<approval.callsUsed { try? attempt.recordCall() }
    }

    private func restore(_ snapshot: Snapshot) {
        previewScene = snapshot.previewScene
        acceptedScene = snapshot.acceptedScene
        findings = snapshot.findings
        candidate = snapshot.candidate
        phase = snapshot.phase
    }
}

/// Scene shot pane: motion preview, accessible description, findings, call count, and accept/discard actions.
struct SceneShotView: View {
    struct FindingRow: Identifiable, Equatable {
        let identifier: String
        let text: String
        let accessibilityLabel: String
        let systemImage: String
        var id: String { identifier }
    }

    struct ActionItem: Equatable {
        let identifier: String
        let title: String
        let accessibilityLabel: String
    }

    struct FailureCard: Equatable {
        let identifier: String
        let reason: String
        let recovery: String
        let accessibilityLabel: String
    }

    static let findingsIdentifier = "camstudio.sceneShot.findings"
    static let findingsEmptyIdentifier = "camstudio.sceneShot.findingsEmpty"
    static let callsIdentifier = "camstudio.sceneShot.calls"
    static let cancelIdentifier = "camstudio.sceneShot.cancel"
    static let acceptingIdentifier = "camstudio.sceneShot.accepting"
    static let discardIdentifier = "camstudio.sceneShot.discard"
    static let followUpIdentifier = "camstudio.sceneShot.followUp"
    static let acceptIdentifier = "camstudio.sceneShot.accept"
    static let failureIdentifier = "camstudio.sceneShot.failure"

    let model: SceneShotModel
    let language: EditionLanguage
    let characters: [String: CharacterDefinition]
    let acceptedHead: (() -> UUID?)?
    let allowsAcceptance: Bool
    let onAccept: (SceneV1) -> Void
    let onFollowUp: () -> Void
    let onRestoreFocus: () -> Void
    let resolveText: (SceneTextSlot, EditionLanguage) -> String
    let onCheckStuckRequest: () async -> ProviderAdmissionRecovery
    @FocusState private var cancelFocused: Bool
    @AccessibilityFocusState(for: .voiceOver) private var cancelVoiceOverFocused: Bool

    init(model: SceneShotModel, language: EditionLanguage = .en,
         characters: [String: CharacterDefinition] = [:],
         acceptedHead: (() -> UUID?)? = nil,
         allowsAcceptance: Bool = true,
         onAccept: @escaping (SceneV1) -> Void = { _ in },
         onFollowUp: @escaping () -> Void = {},
         onRestoreFocus: @escaping () -> Void = {},
         resolveText: @escaping (SceneTextSlot, EditionLanguage) -> String = SceneShotView.defaultSlotText,
         onCheckStuckRequest: @escaping () async -> ProviderAdmissionRecovery = { .blocked(.storageUnverified) }) {
        self.model = model
        self.language = language
        self.characters = characters
        self.acceptedHead = acceptedHead
        self.allowsAcceptance = allowsAcceptance
        self.onAccept = onAccept
        self.onFollowUp = onFollowUp
        self.onRestoreFocus = onRestoreFocus
        self.resolveText = resolveText
        self.onCheckStuckRequest = onCheckStuckRequest
    }

    nonisolated static func defaultSlotText(_ slot: SceneTextSlot, _ language: EditionLanguage) -> String {
        switch slot {
        case .productName: studioText("Product name")
        case let .line(id): String(format: studioText("Script line %@"), id)
        case let .fact(id): String(format: studioText("Product fact %@"), id)
        case let .label(name): SceneLabels.text(for: name)?[language] ?? studioText("Label")
        }
    }

    var previewDescription: String? {
        guard let scene = model.previewScene else { return nil }
        return SceneDescription.describe(scene)[language]
    }

    var findingRows: [FindingRow] {
        model.findings.enumerated().map { index, finding in
            FindingRow(identifier: "camstudio.sceneShot.finding.\(index)",
                       text: finding.text[language],
                       accessibilityLabel: findingAccessibilityLabel(finding),
                       systemImage: finding.source == .lint ? "exclamationmark.triangle" : "text.bubble")
        }
    }

    var showsFindingsList: Bool { !model.isAccepting && !model.findings.isEmpty }
    var showsFindingsEmpty: Bool { !model.isAccepting && model.findings.isEmpty && model.candidate != nil }
    var findingsEmptyText: String { studioText("No scene findings.") }
    var findingsEmptyAccessibilityLabel: String { studioText("No scene findings") }
    var callsAccessibilityLabel: String {
        String(format: studioText("Provider calls used: %d of %d"),
               model.actualCallCount, model.shownCallCount)
    }

    var acceptanceProgress: String? {
        model.isAccepting ? studioText("Accepting scene…") : nil
    }

    var noChangeAnnouncement: String? {
        model.failure == .noChange ? SceneFailure.noChange.reasonText[language] : nil
    }

    var cancelAction: ActionItem? {
        if model.isAccepting {
            let label = studioText("Cancel Scene Acceptance")
            return ActionItem(identifier: Self.cancelIdentifier, title: label, accessibilityLabel: label)
        }
        guard model.phase == .loading else { return nil }
        return ActionItem(identifier: Self.cancelIdentifier,
                          title: studioText("Cancel Scene Request"),
                          accessibilityLabel: studioText("Cancel scene request"))
    }

    var discardAction: ActionItem? {
        guard model.phase != .loading, !model.isAccepting, model.candidate != nil else { return nil }
        return ActionItem(identifier: Self.discardIdentifier,
                          title: studioText("Discard"),
                          accessibilityLabel: studioText("Discard scene candidate"))
    }

    var followUpAction: ActionItem? {
        guard model.phase != .loading, !model.isAccepting, model.canRunFollowUp else { return nil }
        return ActionItem(identifier: Self.followUpIdentifier,
                          title: followUpTitle,
                          accessibilityLabel: followUpAccessibilityLabel)
    }

    var acceptAction: ActionItem? {
        guard allowsAcceptance, model.phase != .loading, !model.isAccepting, model.candidate != nil else { return nil }
        return ActionItem(identifier: Self.acceptIdentifier,
                          title: studioText("Accept Scene"),
                          accessibilityLabel: studioText("Accept scene candidate"))
    }

    var failureCard: FailureCard? {
        guard let failure = model.failure else { return nil }
        let messageLanguage: EditionLanguage = failure == .blocked ? (CamLanguage.isVietnamese ? .vi : .en) : language
        let reason = failure.reasonText[messageLanguage]
        let recovery = failure.recoveryText[messageLanguage]
        return FailureCard(identifier: Self.failureIdentifier, reason: reason, recovery: recovery,
                           accessibilityLabel: recovery.isEmpty ? reason : "\(reason) \(recovery)")
    }

    var showsStuckCheck: Bool { model.failure == .blocked }
    var stuckCheckButtonTitle: String { studioText("Check for Stuck Request") }
    var stuckCheckResultText: String? { model.stuckCheckResult.map(providerAdmissionResultText) }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                previewArea
                if let description = previewDescription {
                    Text(description)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        // Read the selectable text's native AX value; a custom label can recurse in AppKit.
                        .textSelection(.enabled)
                        .accessibilityIdentifier("camstudio.sceneShot.description")
                }
                if let progress = acceptanceProgress {
                    ProgressView(progress)
                        .controlSize(.small)
                        .accessibilityLabel(progress)
                        .accessibilityIdentifier(Self.acceptingIdentifier)
                } else if model.phase == .loading, model.previewScene != nil {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(studioText("Generating a follow-up…")).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(studioText("Generating a follow-up scene"))
                }
                findingsSection
                failureSection
                LabeledContent(studioText("Provider calls"),
                               value: String(format: studioText("%d of %d used"), model.actualCallCount, model.shownCallCount))
                    .accessibilityLabel(callsAccessibilityLabel)
                    .accessibilityIdentifier(Self.callsIdentifier)
                actions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label(studioText("Scene shot"), systemImage: "sparkles.rectangle.stack")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(studioText("Scene shot pane"))
        .accessibilityIdentifier("camstudio.sceneShot")
        .onChange(of: model.failure, initial: true) { _, failure in
            if failure == .noChange, let announcement = noChangeAnnouncement {
                AccessibilityNotification.Announcement(announcement).post()
            }
        }
        .onChange(of: model.isAccepting, initial: true) { wasAccepting, isAccepting in
            if let progress = acceptanceProgress {
                cancelFocused = true
                cancelVoiceOverFocused = true
                AccessibilityNotification.Announcement(progress).post()
            } else if wasAccepting && !isAccepting {
                onRestoreFocus()
            }
        }
    }

    @ViewBuilder private var previewArea: some View {
        if let scene = model.previewScene {
            SceneMotionPreview(scene: scene, language: language, characters: characters, resolveText: resolveText)
        } else if model.phase == .loading {
            VStack(spacing: 8) {
                ProgressView()
                Text(studioText("Generating scene…")).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 180)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(studioText("Generating scene"))
            .accessibilityIdentifier("camstudio.sceneShot.loading")
        } else if !model.isAccepting {
            CamEmptyState(systemImage: "photo.on.rectangle.angled",
                          title: studioText("No scene preview yet"),
                          message: studioText("Generate a scene to preview it here. Nothing is applied until you accept a valid scene."))
                .accessibilityLabel(studioText("No scene preview yet"))
                .accessibilityIdentifier("camstudio.sceneShot.empty")
        }
    }

    @ViewBuilder private var findingsSection: some View {
        if showsFindingsEmpty {
            Text(findingsEmptyText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .accessibilityLabel(findingsEmptyAccessibilityLabel)
                .accessibilityIdentifier(Self.findingsEmptyIdentifier)
        } else if showsFindingsList {
            VStack(alignment: .leading, spacing: 6) {
                Text(studioText("Findings"))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                List(findingRows) { row in
                    CamStatusLabel(row.text, systemImage: row.systemImage, tone: .warning)
                        .accessibilityLabel(row.accessibilityLabel)
                        .accessibilityIdentifier(row.identifier)
                }
                .listStyle(.inset)
                .frame(minHeight: 48, idealHeight: min(160, CGFloat(findingRows.count) * 34 + 8))
                .accessibilityLabel(studioText("Scene findings"))
                .accessibilityIdentifier(Self.findingsIdentifier)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        if let cancel = cancelAction {
            Button(cancel.title, role: .cancel) { cancelSceneRequest() }
                .keyboardShortcut(.cancelAction)
                .focused($cancelFocused)
                .accessibilityFocused($cancelVoiceOverFocused)
                .accessibilityLabel(cancel.accessibilityLabel)
                .accessibilityIdentifier(cancel.identifier)
        } else if acceptAction != nil || discardAction != nil || followUpAction != nil {
            HStack {
                if let discard = discardAction {
                    Button(discard.title, role: .cancel) {
                        discardScene()
                    }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel(discard.accessibilityLabel)
                    .accessibilityIdentifier(discard.identifier)
                }
                Spacer()
                if let followUp = followUpAction {
                    Button(followUp.title) { startFollowUp() }
                        .accessibilityLabel(followUp.accessibilityLabel)
                        .accessibilityIdentifier(followUp.identifier)
                }
                if let accept = acceptAction {
                    Button(accept.title) { acceptScene() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .accessibilityLabel(accept.accessibilityLabel)
                        .accessibilityIdentifier(accept.identifier)
                }
            }
        }
    }

    private var followUpTitle: String {
        model.suggestedFollowUp == .repair ? studioText("Repair Scene") : studioText("Revise Scene")
    }

    private var followUpAccessibilityLabel: String {
        model.suggestedFollowUp == .repair
            ? studioText("Repair scene with the approved batch")
            : studioText("Revise scene from lint findings")
    }

    @ViewBuilder private var failureSection: some View {
        if let failure = model.failure, let card = failureCard {
            VStack(alignment: .leading, spacing: 6) {
                let noChange = failure == .noChange
                CamNoticeCard(tone: noChange ? .info : .warning,
                              systemImage: noChange ? "info.circle" : "exclamationmark.triangle",
                              title: card.reason,
                              message: card.recovery.isEmpty ? nil : card.recovery)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(card.accessibilityLabel)
                    .accessibilityIdentifier(card.identifier)
                if !failure.issues.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(failure.issues.enumerated()), id: \.offset) { index, issue in
                            if !issueDetail(issue).isEmpty {
                                Text(issueDescription(issue))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .accessibilityIdentifier("camstudio.sceneShot.failure.issue.\(index)")
                            }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(studioText("Refusal details"))
                    .accessibilityIdentifier("camstudio.sceneShot.failureDetails")
                }
                if showsStuckCheck {
                    Button(stuckCheckButtonTitle) {
                        Task { model.recordStuckCheck(await onCheckStuckRequest()) }
                    }
                    .accessibilityIdentifier("camstudio.sceneShot.checkStuck")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("camstudio.sceneShot.failureGroup")
        }
        if (model.failure == nil || showsStuckCheck), let text = stuckCheckResultText {
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("camstudio.sceneShot.checkStuckResult")
        }
    }

    private func issueDetail(_ issue: ValidationReport.Issue) -> String {
        var parts: [String] = []
        if !issue.path.isEmpty {
            parts.append(String(format: SceneLocalization.text("At %@", language: language), issue.path))
        }
        if let limit = issue.limit {
            parts.append(String(format: SceneLocalization.text("Limit: %d", language: language), limit))
        }
        return parts.joined(separator: " · ")
    }

    private func issueDescription(_ issue: ValidationReport.Issue) -> String {
        let detail = issueDetail(issue)
        let reason = issue.reason.reasonText[language]
        return detail.isEmpty ? reason : String(format: studioText("%@: %@"), reason, detail)
    }

    func acceptScene() {
        guard acceptAction != nil else { return }
        do {
            let scene = try model.beginAcceptance(acceptedHead: acceptedHead?() ?? model.acceptedHead)
            onAccept(scene)
        } catch {
            // The model keeps the accepted picture and exposes the distinct failure state.
        }
        // A synchronous refusal never mounts the pending controls.
        if !model.isAccepting { onRestoreFocus() }
    }

    func startFollowUp() {
        guard model.canRunFollowUp else { return }
        onFollowUp()
    }

    func discardScene() {
        guard !model.isAccepting else { return }
        _ = model.discard()
    }

    func cancelSceneRequest() {
        if model.isAccepting {
            model.cancelAcceptance()
        } else {
            model.cancel()
        }
    }

    private func findingAccessibilityLabel(_ finding: Finding) -> String {
        let source = finding.source == .lint ? studioText("Lint finding") : studioText("Critic finding")
        if let nodeID = finding.nodeID {
            return String(format: studioText("%@ on %@: %@"), source, nodeID, finding.text[language])
        }
        return String(format: studioText("%@: %@"), source, finding.text[language])
    }
}

/// Motion state for one preview node, derived only from StudioMedia's shot-relative SceneMotion evaluator.
struct ScenePreviewNodeMotion: Equatable, Sendable {
    let camera: SceneMotion.Camera
    let values: [String: SceneAnimationValue]
    let node: SceneNode

    func number(_ prop: String, fallback: Double) -> Double {
        if case let .number(value) = values[prop] { return value }
        return fallback
    }

    func color(_ prop: String) -> String? {
        if case let .color(value) = values[prop] { return value }
        return nil
    }
}

enum ScenePreviewMotion {
    static func state(for node: SceneNode, in scene: SceneV1, at time: Double) -> ScenePreviewNodeMotion {
        let values = SceneMotion.values(for: node, at: time, palette: scene.palette)
        return ScenePreviewNodeMotion(camera: SceneMotion.camera(in: scene, at: time, depth: node.depth),
                                      values: values,
                                      node: SceneMotion.resolved(node, values: values))
    }
}

/// Lightweight in-pane motion preview; character nodes draw pinned CharacterRig geometry from canon, while
/// the export renderer owns final pixels, effects and asset drawing.
struct SceneMotionPreview: View {
    let scene: SceneV1
    let language: EditionLanguage
    let characters: [String: CharacterDefinition]
    let resolveText: (SceneTextSlot, EditionLanguage) -> String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let loopSeconds = 5.0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
            Canvas { graphics, size in
                let seconds = context.date.timeIntervalSinceReferenceDate
                let time = reduceMotion ? 0 : (seconds.truncatingRemainder(dividingBy: Self.loopSeconds) / Self.loopSeconds)
                draw(scene: scene, time: time, language: language, in: &graphics, size: size)
            }
        }
        .aspectRatio(9.0 / 16.0, contentMode: .fit)
        .frame(maxWidth: 220, maxHeight: 391)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary, lineWidth: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SceneDescription.describe(scene)[language])
        .accessibilityAddTraits(.isImage)
        .accessibilityHint(studioText("Animated preview of the scene shot"))
        .accessibilityIdentifier("camstudio.sceneShot.preview")
    }

    private func draw(scene: SceneV1, time: Double, language: EditionLanguage,
                      in context: inout GraphicsContext, size: CGSize) {
        let top = ScenePreviewColor.resolve(scene.background.top, palette: scene.palette) ?? Color(nsColor: .windowBackgroundColor)
        let bottom = ScenePreviewColor.resolve(scene.background.bottom, palette: scene.palette) ?? top
        context.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .linearGradient(Gradient(colors: [top, bottom]), startPoint: .zero,
                                           endPoint: CGPoint(x: 0, y: size.height)))

        for node in scene.nodes {
            let state = ScenePreviewMotion.state(for: node, in: scene, at: time)
            var nodeContext = context
            let camera = state.camera
            if camera.scale != 1 || camera.x != 0 || camera.y != 0 {
                nodeContext.translateBy(x: size.width / 2 + CGFloat(camera.x) * size.width,
                                        y: size.height / 2 + CGFloat(camera.y) * size.height)
                nodeContext.scaleBy(x: CGFloat(camera.scale), y: CGFloat(camera.scale))
                nodeContext.translateBy(x: -size.width / 2, y: -size.height / 2)
            }
            draw(node: node, state: state, time: time, scene: scene, language: language, in: &nodeContext, size: size)
        }
    }

    private func draw(node original: SceneNode, state: ScenePreviewNodeMotion, time: Double, scene: SceneV1,
                      language: EditionLanguage, in context: inout GraphicsContext, size: CGSize) {
        let node = state.node
        let opacity = state.number("opacity", fallback: 1)
        guard opacity > 0.001 else { return }
        let rotation = state.number("rotation", fallback: 0)
        let scale = state.number("scale", fallback: 1)
        var nodeContext = context
        nodeContext.opacity = opacity
        if rotation != 0 || scale != 1 {
            let center = nodeCenter(node, size: size, state: state)
            nodeContext.translateBy(x: center.x, y: center.y)
            nodeContext.rotate(by: .radians(rotation))
            nodeContext.scaleBy(x: scale, y: scale)
            nodeContext.translateBy(x: -center.x, y: -center.y)
        }
        let fillToken = state.color("fill") ?? node.fill
        switch node.kind {
        case .rect:
            let rect = animatedRect(node, size: size, state: state)
            let path = node.radius.map { Path(roundedRect: rect, cornerRadius: CGFloat($0) * size.width) } ?? Path(rect)
            fill(path, fillToken, scene.palette, in: &nodeContext)
            stroke(path, node.stroke, node.strokeW, scene.palette, in: &nodeContext, size: size)
        case .gradient:
            let rect = animatedRect(node, size: size, state: state)
            let top = ScenePreviewColor.resolve(node.top, palette: scene.palette) ?? Color(nsColor: .windowBackgroundColor)
            let bottom = ScenePreviewColor.resolve(node.bottom, palette: scene.palette) ?? top
            nodeContext.fill(Path(rect), with: .linearGradient(Gradient(colors: [top, bottom]),
                                                               startPoint: CGPoint(x: rect.midX, y: rect.minY),
                                                               endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
        case .ellipse:
            let x = state.number("cx", fallback: node.cx ?? 0) * size.width
            let y = state.number("cy", fallback: node.cy ?? 0) * size.height
            let rx = state.number("rx", fallback: node.rx ?? 0) * size.width
            let ry = state.number("ry", fallback: node.ry ?? 0) * size.height
            let path = Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2))
            fill(path, fillToken, scene.palette, in: &nodeContext)
            stroke(path, node.stroke, node.strokeW, scene.palette, in: &nodeContext, size: size)
        case .poly:
            guard let pts = node.pts, pts.count > 2 else { return }
            var path = Path()
            path.move(to: CGPoint(x: pts[0].x * size.width, y: pts[0].y * size.height))
            for point in pts.dropFirst() {
                path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height))
            }
            path.closeSubpath()
            fill(path, fillToken, scene.palette, in: &nodeContext)
            stroke(path, node.stroke, node.strokeW, scene.palette, in: &nodeContext, size: size)
        case .path:
            let path = pathPath(node.d ?? [], size: size)
            fill(path, fillToken, scene.palette, in: &nodeContext)
            stroke(path, node.stroke, node.strokeW, scene.palette, in: &nodeContext, size: size)
        case .text:
            let x = state.number("x", fallback: node.x ?? 0) * size.width
            let y = state.number("y", fallback: node.y ?? 0) * size.height
            let fontSize = max(6, CGFloat(state.number("size", fallback: node.size ?? 0.04)) * size.height)
            let color = ScenePreviewColor.resolve(node.color, palette: scene.palette) ?? Color.primary
            let text = Text(resolveText(node.slot ?? .productName, language))
                .font(.system(size: fontSize, weight: node.weight == .bold ? .bold : .regular))
                .foregroundStyle(color)
            let anchor: UnitPoint = switch node.align {
            case .left: .leading
            case .right: .trailing
            default: .center
            }
            nodeContext.draw(text, at: CGPoint(x: x, y: y), anchor: anchor)
        case .pixelGrid:
            let originX = state.number("x", fallback: node.x ?? 0) * size.width
            let originY = state.number("y", fallback: node.y ?? 0) * size.height
            let gridWidth = state.number("w", fallback: node.w ?? 0.1) * size.width
            let rows = node.rows ?? []
            let columns = rows.map(\.count).max() ?? 0
            let colors = node.colors ?? [:]
            let cells = rows.count * columns
            if cells <= 2_048, !rows.isEmpty, columns > 0 {
                let cellSize = gridWidth / CGFloat(columns)
                for (rowIndex, row) in rows.enumerated() {
                    for (columnIndex, character) in row.enumerated() {
                        let color = ScenePreviewColor.resolve(colors[String(character)], palette: scene.palette)
                        guard let color else { continue }
                        let cell = CGRect(x: originX + CGFloat(columnIndex) * cellSize,
                                          y: originY + CGFloat(rowIndex) * cellSize,
                                          width: cellSize, height: cellSize)
                        nodeContext.fill(Path(cell), with: .color(color))
                    }
                }
            } else {
                // shortcut: dense pixel grids draw one colour in the pane preview; the export renderer draws every cell.
                if let color = ScenePreviewColor.resolve(colors.values.sorted().first, palette: scene.palette) {
                    nodeContext.fill(Path(CGRect(x: originX, y: originY,
                                                 width: gridWidth, height: gridWidth * CGFloat(rows.count) / CGFloat(max(1, columns)))),
                                     with: .color(color))
                }
            }
        case .particles:
            let rect = animatedRect(node, size: size, state: state)
            let count = min(max(0, node.count ?? 0), 200)
            guard count > 0 else { return }
            let color = ScenePreviewColor.resolve(node.color, palette: scene.palette) ?? Color.secondary
            let dot = CGFloat(state.number("size", fallback: node.size ?? 0.01)) * size.width
            var stateBits = UInt64(bitPattern: Int64(node.seed ?? 1)) &+ 0x9E37_79B9_7F4A_7C15
            for index in 0..<count {
                stateBits = stateBits &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let fx = Double((stateBits >> 16) & 0xFFFF) / 65_535
                stateBits = stateBits &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let fy = Double((stateBits >> 16) & 0xFFFF) / 65_535
                let drift = sin(time * 2 * .pi + Double(index)) * 0.004
                let center = CGPoint(x: rect.minX + CGFloat((fx + drift).truncatingRemainder(dividingBy: 1)) * rect.width,
                                     y: rect.minY + CGFloat(fy) * rect.height)
                nodeContext.fill(Path(ellipseIn: CGRect(x: center.x - dot / 2, y: center.y - dot / 2,
                                                        width: dot, height: dot)),
                                 with: .color(color))
            }
        case .image:
            let rect = animatedRect(node, size: size, state: state)
            let path = Path(roundedRect: rect, cornerRadius: 6)
            nodeContext.stroke(path, with: .color(.secondary.opacity(0.7)), lineWidth: 1.5)
        case .character:
            guard let ref = node.ref, let definition = characters[ref],
                  let pose = node.pose, let expression = node.expression,
                  let parts = try? CharacterPreviewArt.parts(definition: definition, pose: pose, expression: expression)
            else { return }
            let x = state.number("x", fallback: node.x ?? 0) * size.width
            let y = state.number("y", fallback: node.y ?? 0) * size.height
            let boxWidth = CGFloat(state.number("size", fallback: node.size ?? 0)) * size.width
            let scale = boxWidth / 240
            guard scale.isFinite, scale > 0 else { return }
            var characterContext = nodeContext
            characterContext.translateBy(x: x, y: y)
            characterContext.scaleBy(x: scale, y: scale)
            let outline = ScenePreviewColor.resolve(CharacterPreviewArt.outlineColor, palette: []) ?? .black
            for part in parts {
                let path = Path(part.path)
                let color = ScenePreviewColor.resolve(part.fill, palette: scene.palette) ?? .primary
                characterContext.fill(path, with: .color(color))
                if part.outlined {
                    characterContext.stroke(path, with: .color(outline), lineWidth: 2.6)
                }
            }
        }
    }

    private func nodeCenter(_ node: SceneNode, size: CGSize, state: ScenePreviewNodeMotion) -> CGPoint {
        switch node.kind {
        case .ellipse:
            return CGPoint(x: state.number("cx", fallback: node.cx ?? 0) * size.width,
                           y: state.number("cy", fallback: node.cy ?? 0) * size.height)
        case .text, .character:
            return CGPoint(x: state.number("x", fallback: node.x ?? 0) * size.width,
                           y: state.number("y", fallback: node.y ?? 0) * size.height)
        default:
            let rect = animatedRect(node, size: size, state: state)
            return CGPoint(x: rect.midX, y: rect.midY)
        }
    }

    private func animatedRect(_ node: SceneNode, size: CGSize, state: ScenePreviewNodeMotion) -> CGRect {
        let x = state.number("x", fallback: node.x ?? 0) * size.width
        let y = state.number("y", fallback: node.y ?? 0) * size.height
        let w = state.number("w", fallback: node.w ?? 1) * size.width
        let h = state.number("h", fallback: node.h ?? 1) * size.height
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private func pathPath(_ commands: [ScenePathCommand], size: CGSize) -> Path {
        var path = Path()
        for command in commands {
            switch command {
            case let .move(point):
                path.move(to: CGPoint(x: point.x * size.width, y: point.y * size.height))
            case let .line(point):
                path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height))
            case let .quad(control, point):
                path.addQuadCurve(to: CGPoint(x: point.x * size.width, y: point.y * size.height),
                                  control: CGPoint(x: control.x * size.width, y: control.y * size.height))
            case let .curve(c1, c2, point):
                path.addCurve(to: CGPoint(x: point.x * size.width, y: point.y * size.height),
                              control1: CGPoint(x: c1.x * size.width, y: c1.y * size.height),
                              control2: CGPoint(x: c2.x * size.width, y: c2.y * size.height))
            case .close:
                path.closeSubpath()
            }
        }
        return path
    }

    private func fill(_ path: Path, _ value: String?, _ palette: [String], in context: inout GraphicsContext) {
        guard let color = ScenePreviewColor.resolve(value, palette: palette) else { return }
        context.fill(path, with: .color(color))
    }

    private func stroke(_ path: Path, _ value: String?, _ width: Double?, _ palette: [String],
                        in context: inout GraphicsContext, size: CGSize) {
        guard let color = ScenePreviewColor.resolve(value, palette: palette) else { return }
        context.stroke(path, with: .color(color), lineWidth: max(1, CGFloat(width ?? 0.004) * size.width))
    }
}

private enum ScenePreviewColor {
    static func resolve(_ value: String?, palette: [String]) -> Color? {
        guard let value else { return nil }
        if value.hasPrefix("p"), let index = Int(value.dropFirst()), palette.indices.contains(index) {
            return resolve(palette[index], palette: [])
        }
        guard value.hasPrefix("#") else { return nil }
        let hex = String(value.dropFirst())
        guard hex.count == 6 || hex.count == 8, let number = UInt64(hex, radix: 16) else { return nil }
        let red: Double
        let green: Double
        let blue: Double
        let alpha: Double
        if hex.count == 8 {
            red = Double((number >> 24) & 0xFF) / 255
            green = Double((number >> 16) & 0xFF) / 255
            blue = Double((number >> 8) & 0xFF) / 255
            alpha = Double(number & 0xFF) / 255
        } else {
            red = Double((number >> 16) & 0xFF) / 255
            green = Double((number >> 8) & 0xFF) / 255
            blue = Double(number & 0xFF) / 255
            alpha = 1
        }
        return Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}
