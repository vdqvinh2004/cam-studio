import Foundation
import StudioCore
import StudioProviders
import Testing
@testable import CamStudio

@Suite @MainActor struct ReviewSessionTests {
    @Test func consentDisclosesTheExactTextAndOnlySelectedInputs() async throws {
        let (document, workspace) = try prepared()
        let episode = try #require(document.activeEpisode)
        let session = ReviewSession()
        let provider = try #require(ProviderRoute(provider: .claude, capability: .text))
        let pending = try session.preparePlan(via: provider, visuals: .photosAndGraphics, selectedPhotos: [], in: document)
        #expect(pending.operation.prompt.contains(episode.brief.text))
        #expect(pending.operation.prompt.contains(episode.id.uuidString))
        #expect(pending.operation.attachmentDigests.isEmpty)
        #expect(document.activeEpisode == episode)
        let plan = candidate(for: episode)
        let transport = ReviewProviderClient(plan: { operation, _, _, _ in
            #expect(operation == pending.operation)
            return .success(plan)
        }, still: { _, _, _ in
            Issue.record("Photo/native choice must not call the still route")
            return .failure(.denied)
        })
        let task = session.confirm(pending, in: document, undo: UndoManager(), client: transport,
                                   activity: ProviderActivity(), allowed: { $0 == provider })
        await (try #require(task)).value
        #expect(session.status == .accepted)
        #expect(document.activeEpisode == plan)
        #expect(document.activeEpisode?.editions.map(\.language) == [.en, .vi])
        #expect(workspace.exportRequest(in: document) == nil)
    }

    @Test func blockedRouteNeverCallsAnAdapter() throws {
        let (document, _) = try prepared()
        let session = ReviewSession()
        let route = try #require(ProviderRoute(provider: .codex, capability: .text))
        let pending = try session.preparePlan(via: route, visuals: .photosAndGraphics, selectedPhotos: [], in: document)
        let client = ReviewProviderClient(plan: { _, _, _, _ in
            Issue.record("Blocked route must not start")
            return .failure(.denied)
        }, still: { _, _, _ in .failure(.denied) })
        let task = session.confirm(pending, in: document, undo: UndoManager(), client: client,
                                   activity: ProviderActivity(), allowed: { _ in false })
        #expect(task == nil)
        #expect(session.status == .failure(.notCleared))
        #expect(document.activeEpisode?.shots.isEmpty == true)
    }

    @Test func stillConsentIsSeparateAndRefusalNeverReplacesTheAcceptedPlan() async throws {
        let (document, _) = try prepared()
        let episode = try #require(document.activeEpisode)
        let ready = try packageWithEpisode(candidate(for: episode), extending: document.package)
        let undo = UndoManager()
        try document.accept(ready, undoManager: undo)
        let accepted = document.activeEpisode
        let session = ReviewSession()
        let pending = try session.prepareStill(in: document)
        #expect(pending.operation.route.capability == .still)
        #expect(pending.operation.route.provider == .codex)
        #expect(pending.operation.attachmentDigests.isEmpty)
        #expect(pending.operation.prompt.contains("illustrative"))
        let client = ReviewProviderClient(plan: { _, _, _, _ in
            Issue.record("A refused Codex still must not silently switch to planning")
            return .failure(.denied)
        }, still: { operation, _, _ in
            #expect(operation == pending.operation)
            return .failure(.refused)
        })
        let activity = ProviderActivity()
        let task = session.confirm(pending, in: document, undo: undo, client: client, activity: activity, allowed: { _ in true })
        await (try #require(task)).value
        #expect(session.status == .failure(.refused))
        #expect(document.activeEpisode == accepted)
        let replay = session.confirm(pending, in: document, undo: undo, client: client, activity: activity, allowed: { _ in true })
        #expect(replay == nil)
    }

    @Test(arguments: [true, false])
    func cancelledOrStaleResultCannotCommit(cancel: Bool) async throws {
        let (document, _) = try prepared()
        let episode = try #require(document.activeEpisode)
        let plan = candidate(for: episode)
        let session = ReviewSession()
        let route = try #require(ProviderRoute(provider: .codex, capability: .text))
        let pending = try session.preparePlan(via: route, visuals: .photosAndGraphics, selectedPhotos: [], in: document)
        let drain = HeldPlan()
        let client = ReviewProviderClient(plan: { _, _, _, _ in await drain.plan(plan) }, still: { _, _, _ in .failure(.denied) })
        let activity = ProviderActivity()
        let undo = UndoManager()
        let task = session.confirm(pending, in: document, undo: undo, client: client,
                                   activity: activity, allowed: { _ in true })
        let job = try #require(task)
        await drain.waitForEntry()
        let anotherWindow = ReviewSession()
        let second = try anotherWindow.preparePlan(via: route, visuals: .photosAndGraphics, selectedPhotos: [], in: document)
        let secondTask = anotherWindow.confirm(second, in: document, undo: undo, client: client, activity: activity, allowed: { _ in true })
        #expect(secondTask == nil)
        #expect(anotherWindow.status == .failure(.busy))
        if cancel { session.cancel() }
        else { try document.accept(appendingRevision(to: document.package), undoManager: undo) }
        #expect(activity.busy)
        await drain.release()
        await job.value
        #expect(document.activeEpisode == episode)
        #expect(!activity.busy)
        #expect(session.status == (cancel ? .failure(.cancelled) : .stale))
    }

    private func prepared() throws -> (StudioDocument, ReviewWorkspace) {
        let document = StudioDocument()
        let workspace = ReviewWorkspace()
        workspace.prompt = "Explain how the lamp turns on."
        workspace.productName = "Lantern"
        try workspace.saveBrief(in: document, undoManager: UndoManager())
        return (document, workspace)
    }

    private func candidate(for episode: Episode) -> Episode {
        let shots = (0..<3).map { i in
            Shot(id: UUID(), range: .init(start: i * 300, end: (i + 1) * 300),
                 visual: .init(template: .productCard, palette: .neutral, layers: [.productName]))
        }
        let editions = [EditionLanguage.en, .vi].map { CutEdition(language: $0, script: [.init(id: UUID(), text: episode.brief.productName)]) }
        return Episode(id: episode.id, brief: episode.brief, canonRevisionID: episode.canonRevisionID, shots: shots, editions: editions)
    }
}

private actor HeldPlan {
    private var entry: CheckedContinuation<Void, Never>?
    private var completion: CheckedContinuation<Void, Never>?
    func plan(_ result: Episode) async -> Result<Episode, ProviderFailure> {
        await withCheckedContinuation { completion = $0; entry?.resume(); entry = nil }
        return .success(result)
    }
    func waitForEntry() async {
        guard completion == nil else { return }
        await withCheckedContinuation { entry = $0 }
    }
    func release() { completion?.resume(); completion = nil }
}
