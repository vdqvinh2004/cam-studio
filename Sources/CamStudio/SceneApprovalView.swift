import CamKit
import CoreGraphics
import Foundation
import StudioCore
import StudioMedia
import StudioProject
import SwiftUI

/// Closed preview-preparation failures shown in the native review surface.
enum SceneApprovalPreviewIssue: Error, Equatable, Sendable {
    case staleTarget
    case editionUnavailable
    case invalidCandidate
    case invalidPackage
    case corruptAssets
    case invalidVisual
    case costOverBudget
    case deadlineExceeded
    case cancelled
    case failed
}

/// Pinned inputs for the app-owned preview: the immutable candidate staged over the saved shot.
struct SceneApprovalPreviewSource: Sendable {
    let shot: Shot
    let productName: String
    let language: EditionLanguage
    let lines: [String: LocalizedText]
    let facts: [String: LocalizedText]
    let characters: [String: CharacterDefinition]
    let assets: [MediaAdmission.Admitted]
    let mode: ShotRenderer.Mode
    let sceneDigest: String
    let target: Target
}

struct SceneApprovalPreviewFrame: Sendable {
    let image: CGImage
    let time: Double
    let frame: Int
    let language: EditionLanguage
    let sceneDigest: String
    let target: Target
}

/// App-owned preview from the exact reviewed candidate and saved target (time 0.5, named edition).
enum SceneApprovalPreview {
    static let time = 0.5

    @MainActor
    static func source(for context: SceneApprovalReviewContext, in document: StudioDocument,
                       language: EditionLanguage) async throws -> SceneApprovalPreviewSource {
        try Task.checkCancellation()
        guard context.candidate.validation.isPass else { throw SceneApprovalPreviewIssue.invalidCandidate }
        guard let head = document.head,
              head.id == context.target.baseRevisionID,
              document.package.graph.project.id == context.target.projectID,
              document.package.graph.project.saveToken == context.target.saveToken,
              let reference = head.snapshot.episodes.first(where: { $0.episodeID == context.target.episodeID }),
              let episode = document.package.episodes[reference] else {
            throw SceneApprovalPreviewIssue.staleTarget
        }
        guard episode.edition(language) != nil else { throw SceneApprovalPreviewIssue.editionUnavailable }
        guard let shotID = context.target.shotID, let shot = episode.shots.first(where: { $0.id == shotID }) else {
            throw SceneApprovalPreviewIssue.staleTarget
        }
        guard let approved = try? SeriesStore.pinnedCanon(in: document, for: episode) else {
            throw SceneApprovalPreviewIssue.invalidPackage
        }
        let digests = Set(episode.record(revisionID: UUID()).assetDigests).union(approved.visualReferences)
        var admitted: [MediaAdmission.Admitted] = []
        for asset in document.package.graph.assets where asset.kind == .photo && digests.contains(asset.digest) {
            try Task.checkCancellation()
            guard let bytes = document.package.media[asset.digest] else {
                throw SceneApprovalPreviewIssue.invalidPackage
            }
            do { admitted.append(try MediaAdmission.admit(asset, bytes: bytes)) }
            catch { throw SceneApprovalPreviewIssue.corruptAssets }
        }
        let visual = shot.visual
        let replacement = ShotVisual(template: .scene, palette: visual.palette,
                                     layers: [.scene(context.candidate.scene)],
                                     keyframes: context.candidate.scene.cameraKeyframes(
                                        frameCount: shot.range.end - shot.range.start),
                                     grade: visual.grade)
        let staged = Shot(id: shot.id, range: shot.range, visual: replacement)
        let slots = episode.sceneTextSlots(approvedFacts: approved.productFacts)
        return SceneApprovalPreviewSource(
            shot: staged, productName: episode.brief.productName, language: language,
            lines: slots.lines, facts: slots.facts, characters: approved.characters,
            assets: admitted, mode: ReviewExportController.renderMode(for: episode, assets: document.package.graph.assets),
            sceneDigest: context.candidate.sceneDigest, target: context.target)
    }

    static func render(_ source: SceneApprovalPreviewSource) async throws -> SceneApprovalPreviewFrame {
        try Task.checkCancellation()
        do {
            let prepared = try ShotRenderer.prepare(source.shot, productName: source.productName,
                                                    assets: source.assets, mode: source.mode, language: source.language,
                                                    lines: source.lines, facts: source.facts,
                                                    characters: source.characters)
            let frame = try await prepared.previewFrame(time: time, shotClock: SceneDeadline.ShotClock())
            try Task.checkCancellation()
            return SceneApprovalPreviewFrame(image: frame.image, time: frame.time, frame: frame.frame,
                                             language: source.language, sceneDigest: source.sceneDigest,
                                             target: source.target)
        } catch let issue as SceneApprovalPreviewIssue {
            throw issue
        } catch is CancellationError {
            throw SceneApprovalPreviewIssue.cancelled
        } catch let issue as SceneDeadline.Issue {
            switch issue {
            case .costOverBudget: throw SceneApprovalPreviewIssue.costOverBudget
            case .deadlineExceeded: throw SceneApprovalPreviewIssue.deadlineExceeded
            }
        } catch is ShotRenderer.Issue {
            throw SceneApprovalPreviewIssue.invalidVisual
        } catch {
            throw SceneApprovalPreviewIssue.failed
        }
    }
}

/// Native review model: app-owned preview preparation bounded by the review deadline and one-time decisions.
@MainActor @Observable final class SceneApprovalModel {
    enum Phase: Equatable, Sendable {
        case preparingPreview
        case ready
        case previewFailed(SceneApprovalPreviewIssue)
        case expired
    }

    typealias SourceLoader = @MainActor @Sendable (SceneApprovalReviewContext) async throws -> SceneApprovalPreviewSource
    typealias Renderer = @Sendable (SceneApprovalPreviewSource) async throws -> SceneApprovalPreviewFrame

    private enum LoadRace {
        case frame(SceneApprovalPreviewFrame)
        case failure(SceneApprovalPreviewIssue)
        case expired
        case cancelled
    }

    let context: SceneApprovalReviewContext
    let language: EditionLanguage
    private(set) var phase: Phase = .preparingPreview
    private(set) var preview: SceneApprovalPreviewFrame?
    private(set) var decision: SceneApprovalReviewDecision?
    @ObservationIgnored private let sourceLoader: SourceLoader
    @ObservationIgnored private let renderer: Renderer
    @ObservationIgnored private let deadline: Duration
    @ObservationIgnored private let onDecision: (SceneApprovalReviewDecision) -> Void
    @ObservationIgnored private var prepareTask: Task<Void, Never>?

    var canApprove: Bool { decision == nil && phase == .ready && preview != nil }
    var canDecline: Bool { decision == nil }

    init(context: SceneApprovalReviewContext, language: EditionLanguage,
         sourceLoader: @escaping SourceLoader, renderer: @escaping Renderer,
         deadline: Duration = .seconds(120),
         onDecision: @escaping (SceneApprovalReviewDecision) -> Void = { _ in }) {
        self.context = context
        self.language = language
        self.sourceLoader = sourceLoader
        self.renderer = renderer
        self.deadline = deadline
        self.onDecision = onDecision
    }

    convenience init(context: SceneApprovalReviewContext, language: EditionLanguage,
                     document: StudioDocument, deadline: Duration = .seconds(120),
                     onDecision: @escaping (SceneApprovalReviewDecision) -> Void = { _ in }) {
        self.init(context: context, language: language, sourceLoader: { context in
            try await SceneApprovalPreview.source(for: context, in: document, language: language)
        }, renderer: SceneApprovalPreview.render, deadline: deadline, onDecision: onDecision)
    }

    func preparePreview() async {
        guard preview == nil, decision == nil, phase == .preparingPreview, prepareTask == nil else { return }
        let job = Task { [weak self] in
            guard let self else { return }
            await self.loadPreview()
        }
        prepareTask = job
        await job.value
        if prepareTask == job { prepareTask = nil }
    }

    private func loadPreview() async {
        let result = await racePreview()
        guard decision == nil else { return }
        switch result {
        case let .frame(frame):
            preview = frame
            phase = .ready
        case .expired:
            phase = .expired
        case let .failure(issue):
            phase = .previewFailed(issue)
        case .cancelled:
            phase = .previewFailed(.cancelled)
        }
    }

    private func racePreview() async -> LoadRace {
        let context = self.context
        let loader = sourceLoader
        let renderer = self.renderer
        let timeout = deadline
        return await withTaskGroup(of: LoadRace.self) { group in
            group.addTask {
                do {
                    let source = try await loader(context)
                    try Task.checkCancellation()
                    return .frame(try await renderer(source))
                } catch let issue as SceneApprovalPreviewIssue {
                    return .failure(issue)
                } catch is CancellationError {
                    return .cancelled
                } catch {
                    return .failure(.failed)
                }
            }
            group.addTask {
                do {
                    try await Task.sleep(for: timeout)
                    return .expired
                } catch {
                    return .cancelled
                }
            }
            for await first in group {
                group.cancelAll()
                return first
            }
            return .cancelled
        }
    }

    func approveOnce() {
        guard decision == nil, canApprove else { return }
        decision = .approveOnce
        prepareTask?.cancel()
        onDecision(.approveOnce)
    }

    func decline() {
        guard decision == nil else { return }
        decision = .decline
        prepareTask?.cancel()
        onDecision(.decline)
    }

    /// Escape and sheet dismissal decline once; an existing decision is never reversed or repeated.
    func dismiss() { decline() }
}

/// Native macOS review sheet for one `scene accept` request.
struct SceneApprovalView: View {
    struct ScopeRow: Identifiable, Equatable {
        let identifier: String
        let label: String
        let value: String
        let accessibilityLabel: String
        var id: String { identifier }
    }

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

    static let containerIdentifier = "camstudio.sceneApproval"
    static let headerIdentifier = "camstudio.sceneApproval.header"
    static let previewIdentifier = "camstudio.sceneApproval.preview"
    static let previewStatusIdentifier = "camstudio.sceneApproval.previewStatus"
    static let scopeIdentifier = "camstudio.sceneApproval.scope"
    static let effectIdentifier = "camstudio.sceneApproval.effect"
    static let findingsIdentifier = "camstudio.sceneApproval.findings"
    static let findingsEmptyIdentifier = "camstudio.sceneApproval.findingsEmpty"
    static let approveIdentifier = "camstudio.sceneApproval.approve"
    static let declineIdentifier = "camstudio.sceneApproval.decline"

    let model: SceneApprovalModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(headerTitle)
                .font(.title2)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(Self.headerIdentifier)
            previewSection
            scopeSection
            LabeledContent(effectLabel, value: effectValue)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(effectLabel): \(effectValue)")
                .accessibilityIdentifier(Self.effectIdentifier)
            findingsSection
            actions
        }
        .padding(20)
        .frame(minWidth: 460, idealWidth: 560)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(studioText("Scene change approval"))
        .accessibilityIdentifier(Self.containerIdentifier)
        .task { await model.preparePreview() }
        .onExitCommand { model.dismiss() }
        .onDisappear { model.dismiss() }
    }

    var headerTitle: String { studioText("Approve scene change?") }
    var scopeTitle: String { studioText("Exact target") }
    var scopeSummary: String { studioText("One shot only") }
    var scopeDetail: String {
        studioText("Approving changes only the selected shot. Other shots, episodes, projects and exports stay unchanged.")
    }
    var effectLabel: String { studioText("Effect") }
    var noOpText: String? {
        model.context.isNoChange ? studioText("This scene is already accepted. Nothing changed.") : nil
    }
    var effectValue: String {
        noOpText ?? studioText("Replaces only the selected shot with the proposed scene.")
    }
    var previewAccessibilityLabel: String {
        SceneDescription.describe(model.context.candidate.scene)[model.language]
    }
    var previewAccessibilityHint: String {
        studioText("App-rendered preview of the proposed scene at time 0.5")
    }
    var previewStatusText: String? {
        guard model.decision == nil else { return nil }
        switch model.phase {
        case .preparingPreview: return studioText("Preparing the app preview…")
        case .expired: return studioText("Review expired. Decline this request and try again.")
        case .previewFailed: return studioText("The app could not prepare a preview for this candidate. Approval is unavailable.")
        case .ready: return nil
        }
    }

    var scopeRows: [ScopeRow] {
        let target = model.context.target
        let rows: [(String, String, String)] = [
            ("project", studioText("Project"), target.projectID.uuidString),
            ("episode", studioText("Episode"), target.episodeID.uuidString),
            ("shot", studioText("Shot"), target.shotID?.uuidString ?? studioText("None")),
            ("package", studioText("Package path"), model.context.physicalPackagePath),
        ]
        return rows.map { key, label, value in
            ScopeRow(identifier: "camstudio.sceneApproval.scope.\(key)", label: label, value: value,
                     accessibilityLabel: "\(label): \(value)")
        }
    }

    var findingRows: [FindingRow] {
        model.context.findings.enumerated().map { index, finding in
            FindingRow(identifier: "camstudio.sceneApproval.finding.\(index)",
                       text: finding.text[model.language],
                       accessibilityLabel: findingAccessibilityLabel(finding),
                       systemImage: finding.source == .lint ? "exclamationmark.triangle" : "text.bubble")
        }
    }

    var findingsEmptyText: String { studioText("No scene findings.") }
    var findingsEmptyAccessibilityLabel: String { studioText("No scene findings") }

    var approveAction: ActionItem? {
        guard model.canApprove else { return nil }
        return ActionItem(identifier: Self.approveIdentifier, title: studioText("Approve Once"),
                          accessibilityLabel: studioText("Approve scene change once"))
    }

    var declineAction: ActionItem? {
        guard model.canDecline else { return nil }
        return ActionItem(identifier: Self.declineIdentifier, title: studioText("Decline"),
                          accessibilityLabel: studioText("Decline scene change"))
    }

    @ViewBuilder private var previewSection: some View {
        if let preview = model.preview {
            Image(decorative: preview.image, scale: 1, orientation: .up)
                .resizable()
                .interpolation(.high)
                .aspectRatio(9.0 / 16.0, contentMode: .fit)
                .frame(maxWidth: 220, maxHeight: 391)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary, lineWidth: 1) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(previewAccessibilityLabel)
                .accessibilityAddTraits(.isImage)
                .accessibilityHint(previewAccessibilityHint)
                .accessibilityIdentifier(Self.previewIdentifier)
        } else if let status = previewStatusText {
            HStack(spacing: 8) {
                if case .preparingPreview = model.phase { ProgressView().controlSize(.small) }
                Text(status).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(status)
            .accessibilityIdentifier(Self.previewStatusIdentifier)
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
        }
    }

    @ViewBuilder private var scopeSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(scopeTitle)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ForEach(scopeRows) { row in
                LabeledContent(row.label, value: row.value)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(row.accessibilityLabel)
                    .accessibilityIdentifier(row.identifier)
            }
            Text(scopeSummary)
                .font(.subheadline.weight(.semibold))
            Text(scopeDetail)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(scopeTitle)
        .accessibilityIdentifier(Self.scopeIdentifier)
    }

    @ViewBuilder private var findingsSection: some View {
        if findingRows.isEmpty {
            Text(findingsEmptyText)
                .font(.callout)
                .foregroundStyle(.secondary)
                .accessibilityLabel(findingsEmptyAccessibilityLabel)
                .accessibilityIdentifier(Self.findingsEmptyIdentifier)
        } else {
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
        HStack {
            if let decline = declineAction {
                Button(decline.title, role: .cancel) { model.decline() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel(decline.accessibilityLabel)
                    .accessibilityIdentifier(decline.identifier)
            }
            Spacer()
            if let approve = approveAction {
                Button(approve.title) { model.approveOnce() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityLabel(approve.accessibilityLabel)
                    .accessibilityIdentifier(approve.identifier)
            }
        }
    }

    private func findingAccessibilityLabel(_ finding: Finding) -> String {
        let source = finding.source == .lint ? studioText("Lint finding") : studioText("Critic finding")
        if let nodeID = finding.nodeID {
            return String(format: studioText("%@ on %@: %@"), source, nodeID, finding.text[model.language])
        }
        return String(format: studioText("%@: %@"), source, finding.text[model.language])
    }
}
