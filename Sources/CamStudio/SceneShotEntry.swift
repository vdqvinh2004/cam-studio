import Foundation
import StudioCore
import StudioMedia
import StudioProviders

/// Document-window owner for the scene workflow: the toolbar/menu entry prepares one approval request, the
/// sheet's approved `SceneApprovalBatch` owns the draft and follow-ups, and accept commits through the current head.
@MainActor @Observable final class SceneShotEntry {
    enum Issue: Equatable {
        case noCut
        case unavailable
        case commitFailed

        var message: String {
            switch self {
            case .noCut:
                studioText("Open a cut with at least one shot before adding a scene shot.")
            case .unavailable:
                studioText("Choose a qualified scene route and an available scene style, then try again.")
            case .commitFailed:
                studioText("The scene could not be generated. The shot is unchanged.")
            }
        }
    }

    var request: SceneApprovalRequest?
    private(set) var model: SceneShotModel?
    private(set) var issue: Issue?
    @ObservationIgnored private var lintInput = SceneLint.Input(productName: LocalizedText(en: "", vi: ""))
    @ObservationIgnored private(set) var draftTask: Task<Void, Never>?

    init(model: SceneShotModel? = nil) {
        self.model = model
    }

    /// The Add Scene Shot command is offered only when a cut with at least one shot is open.
    static func canAddShot(in document: StudioDocument) -> Bool {
        document.activeEpisode?.shots.isEmpty == false
    }

    /// Bound to the Add Scene Shot toolbar button and menu item.
    func addSceneShot(in document: StudioDocument, workspace: ReviewWorkspace, settings: StudioSettings) {
        issue = nil
        guard Self.canAddShot(in: document), let shot = document.activeEpisode?.shots.first else {
            issue = .noCut
            return
        }
        guard let route = settings.providers.routes.first(where: {
            $0.route.capability == .scene && $0.availability == .ready
                && settings.providerAuthorization(for: $0.route) != nil
        })?.route,
              let authorization = settings.providerAuthorization(for: route),
              let identity = authorization.cliIdentity else {
            issue = .unavailable
            return
        }
        let offered = StyleRelease.Style.allCases.filter { StyleRelease.isOffered($0, on: route.provider.rawValue) }
        guard let style = offered.contains(workspace.sceneStyle) ? workspace.sceneStyle : offered.first else {
            issue = .unavailable
            return
        }
        do {
            let preparation = try workspace.prepareSceneApproval(shotID: shot.id, via: route,
                                                                 identity: identity, style: style,
                                                                 in: document)
            lintInput = preparation.lintInput
            request = preparation.request
        } catch {
            request = nil
            issue = .unavailable
        }
    }

    /// Bound to the approval sheet's Decline action; no batch is created and nothing is sent.
    func declineSceneApproval() {
        request = nil
    }

    /// Bound to the approval sheet's Approve action. The approved batch is the single consent owner for the
    /// draft, optional repair/revise follow-ups and cancellation in the embedded `SceneShotView`.
    @discardableResult
    func approveSceneApproval(_ batch: SceneApprovalBatch, in document: StudioDocument,
                              settings: StudioSettings) -> SceneShotModel? {
        guard let pending = request, batch.request.id == pending.id else { return nil }
        request = nil
        issue = nil
        let next = SceneShotModel(approval: batch,
                                  acceptedScene: Self.acceptedScene(in: document, shotID: pending.shotID))
        model = next
        guard let authorization = settings.providerAuthorization(for: pending.route),
              authorization.cliIdentity == pending.identity else {
            issue = .unavailable
            return next
        }
        let input = lintInput
        let client = settings.providers.client
        draftTask = next.runCall(acceptedHead: document.head?.id ?? next.baseRevisionID,
                                 authorization: authorization) { claim in
            try await Self.produce(claim: claim, client: client, lintInput: input)
        }
        return next
    }

    /// Bound to `SceneShotView`'s optional follow-up action; it stays inside the approved three-call batch.
    @discardableResult
    func followUpScene(in document: StudioDocument, settings: StudioSettings) -> Task<Void, Never>? {
        guard let model, let request = model.approval?.request,
              let authorization = settings.providerAuthorization(for: request.route),
              authorization.cliIdentity == request.identity else {
            issue = .unavailable
            return nil
        }
        let input = lintInput
        let client = settings.providers.client
        return model.runFollowUp(acceptedHead: document.head?.id ?? model.baseRevisionID,
                                 authorization: authorization) { claim in
            try await Self.produce(claim: claim, client: client, lintInput: input)
        }
    }

    /// Bound to `SceneShotView`'s Accept action; renders and commits one revision only against the live head.
    /// The pane stays on the prior accepted picture until the session reports committed, stale, failed or cancelled.
    @discardableResult
    func acceptScene(_ scene: SceneV1, in document: StudioDocument, undo: UndoManager?,
                     session: ReviewSession) -> Task<Void, Never>? {
        guard let model else { return nil }
        if !model.isAccepting {
            do {
                _ = try model.beginAcceptance(acceptedHead: document.head?.id ?? model.acceptedHead)
            } catch {
                return nil
            }
        }
        guard let ticket = model.acceptanceTicket else { return nil }
        guard let undo else {
            model.finishAcceptance(.failed, ticket: ticket)
            issue = .unavailable
            return nil
        }
        issue = nil
        model.bindAcceptanceCancellation(for: ticket) { [weak model] in
            guard let model else { return }
            if session.isSceneRunning {
                session.cancelSceneGeneration()
            }
            model.finishAcceptance(Self.acceptanceOutcome(for: session.sceneStatus, scene: scene), ticket: ticket)
        }
        let job = session.acceptSceneShot(scene, shotID: model.shotID, baseRevisionID: model.baseRevisionID,
                                          in: document, undo: undo)
        guard let job else {
            issue = .commitFailed
            model.finishAcceptance(Self.acceptanceOutcome(for: session.sceneStatus, scene: scene), ticket: ticket)
            return nil
        }
        return Task { [weak model] in
            await job.value
            guard let model else { return }
            model.finishAcceptance(Self.acceptanceOutcome(for: session.sceneStatus, scene: scene), ticket: ticket)
        }
    }

    private static func acceptanceOutcome(for status: ReviewSession.SceneStatus,
                                          scene: SceneV1) -> SceneShotModel.AcceptanceOutcome {
        switch status {
        case .accepted: .committed(scene)
        case .stale: .stale
        case .failure(.cancelled): .cancelled
        default: .failed
        }
    }

    /// The current accepted scene layer for a shot, used as the pane's preserved picture before a new draft.
    static func acceptedScene(in document: StudioDocument, shotID: UUID) -> SceneV1? {
        if let issue = document.sceneShotIssues[shotID], issue != .unclearedScenePhoto { return nil }
        guard let shot = document.activeEpisode?.shots.first(where: { $0.id == shotID }) else { return nil }
        for layer in shot.visual.layers {
            if case let .scene(scene) = layer { return scene }
        }
        return nil
    }

    private static func produce(claim: SceneApprovalBatch.Claim, client: ReviewProviderClient,
                                lintInput: SceneLint.Input) async throws -> (SceneShotModel.Draft, ProviderSceneReply) {
        let reply = try await client.sceneApproval(claim, { _ in }).get()
        let decoded = try? SceneV1.decode(reply.payload)
        let scene = decoded ?? SceneV1(style: .review, nodes: [])
        let findings = decoded.map { SceneLint.findings(in: $0, input: lintInput) } ?? []
        return (SceneShotModel.Draft(scene: scene, findings: findings), reply)
    }
}
