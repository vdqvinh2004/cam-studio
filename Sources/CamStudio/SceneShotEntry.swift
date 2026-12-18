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

        var message: String {
            switch self {
            case .noCut:
                studioText("Open a cut with at least one shot before adding a scene shot.")
            case .unavailable:
                studioText("Choose a qualified scene route and an available scene style, then try again.")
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

    static func canAddShot(in document: StudioDocument) -> Bool {
        !document.isAcceptingScene && document.activeEpisode?.shots.isEmpty == false
    }

    /// Bound to the Add Scene Shot toolbar button and menu item.
    func addSceneShot(in document: StudioDocument, workspace: ReviewWorkspace, settings: StudioSettings) {
        guard !document.isAcceptingScene else { return }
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
        guard !document.isAcceptingScene, document.head?.id == pending.baseRevisionID else {
            batch.cancel()
            return nil
        }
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

    /// Bound to `SceneShotView`'s Accept action; renders and commits one revision only against the live head, or
    /// reports noChange when that scene is already accepted. The pane stays on the prior accepted picture until
    /// the session reports committed, noChange, stale, failed or cancelled.
    @discardableResult
    func acceptScene(_ scene: SceneV1, in document: StudioDocument, undo: UndoManager?,
                     session: ReviewSession) -> Task<Void, Never>? {
        guard let model, let ticket = model.acceptanceTicket,
              model.bindAcceptanceCancellation(for: ticket, { [weak session] in session?.cancelSceneGeneration() })
        else { return nil }
        guard let undo else {
            model.finishAcceptance(.failed, ticket: ticket)
            issue = .unavailable
            return nil
        }
        issue = nil
        request = nil
        return session.acceptSceneShot(scene, shotID: model.shotID, baseRevisionID: model.baseRevisionID,
                                       in: document, undo: undo) { [weak model] outcome in
            model?.finishAcceptance(outcome, ticket: ticket)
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
