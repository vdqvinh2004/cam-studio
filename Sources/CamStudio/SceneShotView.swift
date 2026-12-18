import CamKit
import Foundation
import StudioCore
import StudioProviders
import SwiftUI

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

    private struct Snapshot {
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
    private(set) var attempt: SceneAttempt
    private(set) var phase: Phase = .empty
    private(set) var previewScene: SceneV1?
    private(set) var acceptedScene: SceneV1?
    private(set) var findings: [Finding] = []
    private(set) var candidate: Candidate?
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var activeTicket: UUID?
    @ObservationIgnored private var activeSnapshot: Snapshot?

    init(approval: SceneApprovalBatch) {
        let request = approval.request
        let sceneStyle = SceneStyle(rawValue: request.style.rawValue) ?? .review
        shotID = request.shotID
        baseRevisionID = request.baseRevisionID
        style = sceneStyle
        self.approval = approval
        attempt = SceneAttempt(requestID: request.id, baseRevisionID: request.baseRevisionID,
                               shotID: request.shotID, style: sceneStyle)
    }

    init(shotID: UUID, baseRevisionID: UUID, style: SceneStyle) {
        self.shotID = shotID
        self.baseRevisionID = baseRevisionID
        self.style = style
        approval = nil
        attempt = SceneAttempt(requestID: UUID(), baseRevisionID: baseRevisionID, shotID: shotID, style: style)
    }

    var shownCallCount: Int { approval == nil ? attempt.callCap : SceneApprovalBatch.callCap }
    var actualCallCount: Int { approval?.callsUsed ?? attempt.callsUsed }
    var callsRemaining: Int { approval?.callsRemaining ?? shownCallCount }

    func description(_ language: EditionLanguage) -> String {
        guard let previewScene else { return "" }
        return SceneDescription.describe(previewScene)[language]
    }

    @discardableResult
    func present(_ draft: Draft) throws -> Candidate? {
        findings = draft.findings
        guard draft.validation.isPass else {
            candidate = nil
            previewScene = acceptedScene
            phase = acceptedScene == nil ? .empty : .ready
            return nil
        }
        let next = try Candidate(shotID: shotID, baseRevisionID: baseRevisionID,
                                 scene: draft.scene, validation: draft.validation)
        candidate = next
        previewScene = draft.scene
        phase = .ready
        return next
    }

    @discardableResult
    func discard() -> Candidate? {
        let discarded = candidate
        candidate = nil
        previewScene = acceptedScene
        findings = []
        phase = acceptedScene == nil ? .empty : .ready
        return discarded
    }

    func accept(acceptedHead: UUID) throws -> SceneV1 {
        guard let candidate else { throw Issue.noCandidate }
        do {
            let scene = try candidate.accept(acceptedHead: acceptedHead)
            approval?.cancel()
            self.candidate = nil
            acceptedScene = scene
            previewScene = scene
            phase = .ready
            if !attempt.isTerminal { try? attempt.finish(.candidate) }
            return scene
        } catch {
            self.candidate = nil
            previewScene = acceptedScene
            findings = []
            phase = acceptedScene == nil ? .empty : .ready
            throw error
        }
    }

    @discardableResult
    func discardStale(acceptedHead: UUID) -> [Candidate] {
        guard let candidate, candidate.baseRevisionID != acceptedHead else { return [] }
        self.candidate = nil
        previewScene = acceptedScene
        findings = []
        phase = acceptedScene == nil ? .empty : .ready
        return [candidate]
    }

    /// Claims one call against the shown batch and the attempt cap, then awaits the provider operation.
    /// A cancelled or superseded result is dropped and the previous preview/findings are restored.
    @discardableResult
    func runCall(acceptedHead: UUID, authorization: ProviderAuthorization,
                 operation: @escaping @Sendable (SceneApprovalBatch.Claim) async throws -> (Draft, ProviderSceneReply)) -> Task<Void, Never>? {
        guard phase != .loading, !attempt.isTerminal, let approval,
              let claim = approval.claimCall(shotID: shotID, baseRevisionID: acceptedHead, authorization: authorization) else { return nil }
        let ticket = claim.operation.id
        let snapshot = Snapshot(previewScene: previewScene, acceptedScene: acceptedScene,
                                findings: findings, candidate: candidate, phase: phase)
        activeTicket = ticket
        activeSnapshot = snapshot
        phase = .loading
        let task = Task { [weak self] in
            do {
                let (draft, reply) = try await operation(claim)
                try Task.checkCancellation()
                guard let self, self.activeTicket == ticket else { return }
                guard (!draft.validation.isPass || (try? SceneV1.decode(reply.payload)) == draft.scene),
                      approval.recordReply(reply, lint: draft.findings) else { throw Issue.replyMismatch }
                self.syncCallCount()
                self.activeTicket = nil
                self.activeSnapshot = nil
                self.runTask = nil
                _ = try? self.present(draft)
            } catch is CancellationError {
                guard let self, self.activeTicket == ticket else { return }
                self.activeTicket = nil
                self.activeSnapshot = nil
                self.runTask = nil
                approval.cancel()
                self.syncCallCount()
                self.restore(snapshot)
                if !self.attempt.isTerminal { try? self.attempt.finish(.cancelled) }
            } catch {
                guard let self, self.activeTicket == ticket else { return }
                self.activeTicket = nil
                self.activeSnapshot = nil
                self.runTask = nil
                approval.cancel()
                self.syncCallCount()
                self.restore(snapshot)
                if !self.attempt.isTerminal { try? self.attempt.finish(.failed) }
            }
        }
        runTask = task
        return task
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
    let model: SceneShotModel
    let language: EditionLanguage
    let onAccept: (SceneV1) -> Void
    let resolveText: (SceneTextSlot, EditionLanguage) -> String
    @State private var actionIssue: String?

    init(model: SceneShotModel, language: EditionLanguage = .en,
         onAccept: @escaping (SceneV1) -> Void = { _ in },
         resolveText: @escaping (SceneTextSlot, EditionLanguage) -> String = SceneShotView.defaultSlotText) {
        self.model = model
        self.language = language
        self.onAccept = onAccept
        self.resolveText = resolveText
    }

    nonisolated static func defaultSlotText(_ slot: SceneTextSlot, _ language: EditionLanguage) -> String {
        switch slot {
        case .productName: studioText("Product name")
        case let .line(id): String(format: studioText("Script line %@"), id)
        case let .fact(id): String(format: studioText("Product fact %@"), id)
        case let .label(name): SceneLabels.text(for: name)?[language] ?? studioText("Label")
        }
    }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                previewArea
                if let scene = model.previewScene {
                    Text(SceneDescription.describe(scene)[language])
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .accessibilityLabel(studioText("Scene description"))
                        .accessibilityIdentifier("camstudio.sceneShot.description")
                }
                if model.phase == .loading, model.previewScene != nil {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(studioText("Generating a follow-up…")).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(studioText("Generating a follow-up scene"))
                }
                findingsSection
                LabeledContent(studioText("Provider calls"),
                               value: String(format: studioText("%d of %d used"), model.actualCallCount, model.shownCallCount))
                    .accessibilityLabel(String(format: studioText("Provider calls used: %d of %d"),
                                               model.actualCallCount, model.shownCallCount))
                    .accessibilityIdentifier("camstudio.sceneShot.calls")
                if let actionIssue {
                    CamNoticeCard(tone: .warning, systemImage: "exclamationmark.triangle",
                                  title: actionIssue)
                        .accessibilityIdentifier("camstudio.sceneShot.issue")
                }
                actions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label(studioText("Scene shot"), systemImage: "sparkles.rectangle.stack")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(studioText("Scene shot pane"))
        .accessibilityIdentifier("camstudio.sceneShot")
    }

    @ViewBuilder private var previewArea: some View {
        if let scene = model.previewScene {
            SceneMotionPreview(scene: scene, language: language, resolveText: resolveText)
        } else if model.phase == .loading {
            VStack(spacing: 8) {
                ProgressView()
                Text(studioText("Generating scene…")).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 180)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(studioText("Generating scene"))
            .accessibilityIdentifier("camstudio.sceneShot.loading")
        } else {
            CamEmptyState(systemImage: "photo.on.rectangle.angled",
                          title: studioText("No scene preview yet"),
                          message: studioText("Generate a scene to preview it here. Nothing is applied until you accept a valid scene."))
                .accessibilityLabel(studioText("No scene preview yet"))
                .accessibilityIdentifier("camstudio.sceneShot.empty")
        }
    }

    @ViewBuilder private var findingsSection: some View {
        if !model.findings.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(studioText("Findings"))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                List(Array(model.findings.enumerated()), id: \.offset) { index, finding in
                    CamStatusLabel(finding.text[language],
                                   systemImage: finding.source == .lint ? "exclamationmark.triangle" : "text.bubble",
                                   tone: .warning)
                        .accessibilityLabel(findingAccessibilityLabel(finding))
                        .accessibilityIdentifier("camstudio.sceneShot.finding.\(index)")
                }
                .listStyle(.inset)
                .frame(minHeight: 48, idealHeight: min(160, CGFloat(model.findings.count) * 34 + 8))
                .accessibilityLabel(studioText("Scene findings"))
                .accessibilityIdentifier("camstudio.sceneShot.findings")
            }
        }
    }

    @ViewBuilder private var actions: some View {
        if model.phase == .loading {
            Button(studioText("Cancel Scene Request"), role: .cancel) { model.cancel() }
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(studioText("Cancel scene request"))
                .accessibilityIdentifier("camstudio.sceneShot.cancel")
        } else if model.candidate != nil {
            HStack {
                Button(studioText("Discard"), role: .cancel) {
                    model.discard()
                    actionIssue = nil
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel(studioText("Discard scene candidate"))
                .accessibilityIdentifier("camstudio.sceneShot.discard")
                Spacer()
                Button(studioText("Accept Scene")) { accept() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityLabel(studioText("Accept scene candidate"))
                    .accessibilityIdentifier("camstudio.sceneShot.accept")
            }
        }
    }

    private func accept() {
        do {
            let scene = try model.accept(acceptedHead: model.baseRevisionID)
            actionIssue = nil
            onAccept(scene)
        } catch Candidate.Failure.staleBase {
            actionIssue = studioText("The project changed before acceptance. This candidate was discarded.")
        } catch {
            actionIssue = studioText("Couldn’t accept this scene candidate.")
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

/// Lightweight in-pane motion preview; the export renderer owns final pixels, effects and asset drawing.
private struct SceneMotionPreview: View {
    let scene: SceneV1
    let language: EditionLanguage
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

        let camera = camera(at: time)
        var sceneContext = context
        sceneContext.translateBy(x: size.width / 2 + camera.x * size.width, y: size.height / 2 + camera.y * size.height)
        sceneContext.scaleBy(x: camera.scale, y: camera.scale)
        sceneContext.translateBy(x: -size.width / 2, y: -size.height / 2)
        for node in scene.nodes {
            draw(node: node, scene: scene, time: time, language: language, in: &sceneContext, size: size)
        }
    }

    private func camera(at time: Double) -> (scale: Double, x: Double, y: Double) {
        guard let first = scene.camera.first else { return (1, 0, 0) }
        if time <= first.t { return (first.scale, first.x, first.y) }
        for index in 1..<scene.camera.count {
            let before = scene.camera[index - 1], after = scene.camera[index]
            if time <= after.t {
                let raw = (time - before.t) / max(1e-9, after.t - before.t)
                let t = ease(after.ease, raw)
                return (before.scale + (after.scale - before.scale) * t,
                        before.x + (after.x - before.x) * t,
                        before.y + (after.y - before.y) * t)
            }
        }
        let last = scene.camera[scene.camera.count - 1]
        return (last.scale, last.x, last.y)
    }

    private func draw(node: SceneNode, scene: SceneV1, time: Double, language: EditionLanguage,
                      in context: inout GraphicsContext, size: CGSize) {
        let opacity = numericTrack(node, "opacity", at: time) ?? 1
        guard opacity > 0.001 else { return }
        let rotation = numericTrack(node, "rotation", at: time) ?? 0
        let scale = numericTrack(node, "scale", at: time) ?? 1
        var nodeContext = context
        nodeContext.opacity = opacity
        if rotation != 0 || scale != 1 {
            let center = nodeCenter(node, size: size, time: time)
            nodeContext.translateBy(x: center.x, y: center.y)
            nodeContext.rotate(by: .radians(rotation))
            nodeContext.scaleBy(x: scale, y: scale)
            nodeContext.translateBy(x: -center.x, y: -center.y)
        }
        switch node.kind {
        case .rect:
            let rect = animatedRect(node, size: size, time: time)
            let path = node.radius.map { Path(roundedRect: rect, cornerRadius: CGFloat($0) * size.width) } ?? Path(rect)
            fill(path, node.fill, scene.palette, in: &nodeContext)
            stroke(path, node.stroke, node.strokeW, scene.palette, in: &nodeContext, size: size)
        case .gradient:
            let rect = animatedRect(node, size: size, time: time)
            let top = ScenePreviewColor.resolve(node.top, palette: scene.palette) ?? Color(nsColor: .windowBackgroundColor)
            let bottom = ScenePreviewColor.resolve(node.bottom, palette: scene.palette) ?? top
            nodeContext.fill(Path(rect), with: .linearGradient(Gradient(colors: [top, bottom]),
                                                               startPoint: CGPoint(x: rect.midX, y: rect.minY),
                                                               endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
        case .ellipse:
            let x = (numericTrack(node, "x", at: time) ?? node.cx ?? 0) * size.width
            let y = (numericTrack(node, "y", at: time) ?? node.cy ?? 0) * size.height
            let rx = (node.rx ?? 0) * size.width, ry = (node.ry ?? 0) * size.height
            let path = Path(ellipseIn: CGRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2))
            fill(path, node.fill, scene.palette, in: &nodeContext)
            stroke(path, node.stroke, node.strokeW, scene.palette, in: &nodeContext, size: size)
        case .poly:
            guard let pts = node.pts, pts.count > 2 else { return }
            var path = Path()
            path.move(to: CGPoint(x: pts[0].x * size.width, y: pts[0].y * size.height))
            for point in pts.dropFirst() {
                path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height))
            }
            path.closeSubpath()
            fill(path, node.fill, scene.palette, in: &nodeContext)
            stroke(path, node.stroke, node.strokeW, scene.palette, in: &nodeContext, size: size)
        case .path:
            let path = pathPath(node.d ?? [], size: size)
            fill(path, node.fill, scene.palette, in: &nodeContext)
            stroke(path, node.stroke, node.strokeW, scene.palette, in: &nodeContext, size: size)
        case .text:
            let x = (numericTrack(node, "x", at: time) ?? node.x ?? 0) * size.width
            let y = (numericTrack(node, "y", at: time) ?? node.y ?? 0) * size.height
            let fontSize = max(6, CGFloat(node.size ?? 0.04) * size.height)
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
            let rect = animatedRect(node, size: size, time: time)
            let rows = node.rows ?? []
            let colors = node.colors ?? [:]
            let cells = rows.count * (rows.map(\.count).max() ?? 0)
            if cells <= 2_048, !rows.isEmpty {
                let cellW = rect.width / CGFloat(rows.map(\.count).max() ?? 1)
                let cellH = rect.height / CGFloat(rows.count)
                for (rowIndex, row) in rows.enumerated() {
                    for (columnIndex, character) in row.enumerated() {
                        let color = ScenePreviewColor.resolve(colors[String(character)], palette: scene.palette)
                        guard let color else { continue }
                        let cell = CGRect(x: rect.minX + CGFloat(columnIndex) * cellW,
                                          y: rect.minY + CGFloat(rowIndex) * cellH, width: cellW, height: cellH)
                        nodeContext.fill(Path(cell), with: .color(color))
                    }
                }
            } else {
                // shortcut: dense pixel grids draw one colour in the pane preview; the export renderer draws every cell.
                if let color = ScenePreviewColor.resolve(colors.values.sorted().first, palette: scene.palette) {
                    nodeContext.fill(Path(rect), with: .color(color))
                }
            }
        case .particles:
            let rect = animatedRect(node, size: size, time: time)
            let count = min(max(0, node.count ?? 0), 200)
            guard count > 0 else { return }
            let color = ScenePreviewColor.resolve(node.color, palette: scene.palette) ?? Color.secondary
            let dot = CGFloat(node.size ?? 0.01) * size.width
            var state = UInt64(bitPattern: Int64(node.seed ?? 1)) &+ 0x9E37_79B9_7F4A_7C15
            for index in 0..<count {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let fx = Double((state >> 16) & 0xFFFF) / 65_535
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let fy = Double((state >> 16) & 0xFFFF) / 65_535
                let drift = sin(time * 2 * .pi + Double(index)) * 0.004
                let center = CGPoint(x: rect.minX + CGFloat((fx + drift).truncatingRemainder(dividingBy: 1)) * rect.width,
                                     y: rect.minY + CGFloat(fy) * rect.height)
                nodeContext.fill(Path(ellipseIn: CGRect(x: center.x - dot / 2, y: center.y - dot / 2,
                                                        width: dot, height: dot)),
                                 with: .color(color))
            }
        case .image:
            let rect = animatedRect(node, size: size, time: time)
            let path = Path(roundedRect: rect, cornerRadius: 6)
            nodeContext.stroke(path, with: .color(.secondary.opacity(0.7)), lineWidth: 1.5)
        case .character:
            let x = (numericTrack(node, "x", at: time) ?? node.x ?? 0) * size.width
            let y = (numericTrack(node, "y", at: time) ?? node.y ?? 0) * size.height
            let height = CGFloat(node.size ?? 0.4) * size.height
            let body = CGRect(x: x - height * 0.2, y: y, width: height * 0.4, height: height)
            let head = CGRect(x: x - height * 0.14, y: y - height * 0.34, width: height * 0.28, height: height * 0.28)
            nodeContext.fill(Path(roundedRect: body, cornerRadius: height * 0.12), with: .color(.secondary.opacity(0.55)))
            nodeContext.fill(Path(ellipseIn: head), with: .color(.secondary.opacity(0.55)))
        }
    }

    private func nodeCenter(_ node: SceneNode, size: CGSize, time: Double) -> CGPoint {
        switch node.kind {
        case .ellipse:
            return CGPoint(x: (node.cx ?? 0) * size.width, y: (node.cy ?? 0) * size.height)
        case .text, .character:
            return CGPoint(x: (node.x ?? 0) * size.width, y: (node.y ?? 0) * size.height)
        default:
            let rect = animatedRect(node, size: size, time: time)
            return CGPoint(x: rect.midX, y: rect.midY)
        }
    }

    private func animatedRect(_ node: SceneNode, size: CGSize, time: Double) -> CGRect {
        let x = (numericTrack(node, "x", at: time) ?? node.x ?? 0) * size.width
        let y = (numericTrack(node, "y", at: time) ?? node.y ?? 0) * size.height
        let w = (numericTrack(node, "w", at: time) ?? node.w ?? 1) * size.width
        let h = (numericTrack(node, "h", at: time) ?? node.h ?? 1) * size.height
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

    private func numericTrack(_ node: SceneNode, _ prop: String, at time: Double) -> Double? {
        guard let track = node.anim.first(where: { $0.prop == prop }), !track.keys.isEmpty else { return nil }
        func number(_ value: SceneAnimationValue) -> Double? {
            if case let .number(number) = value { return number }
            return nil
        }
        if time <= track.keys[0].t { return number(track.keys[0].value) }
        if let last = track.keys.last, time >= last.t { return number(last.value) }
        for index in 1..<track.keys.count {
            let before = track.keys[index - 1], after = track.keys[index]
            if time <= after.t, let a = number(before.value), let b = number(after.value) {
                let raw = (time - before.t) / max(1e-9, after.t - before.t)
                let t = ease(track.ease, raw)
                return a + (b - a) * t
            }
        }
        return nil
    }

    private func ease(_ ease: SceneEase, _ progress: Double) -> Double {
        let t = min(1, max(0, progress))
        switch ease {
        case .linear: return t
        case .easeIn: return t * t
        case .out: return 1 - (1 - t) * (1 - t)
        case .inOut: return t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
        }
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
