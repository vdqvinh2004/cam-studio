import CamKit
import Foundation
import StudioCore
import Testing
@testable import StudioProviders
@testable import CamStudio

private actor EntryGate {
    private var entered = false
    private var entryWaiters: [CheckedContinuation<Void, Never>] = []
    private var released = false
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if released { return }
        entered = true
        let waiters = entryWaiters
        entryWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
        await withCheckedContinuation { continuation in
            if released { continuation.resume() } else { releaseWaiters.append(continuation) }
        }
    }

    func waitForEntry() async {
        if entered { return }
        await withCheckedContinuation { entryWaiters.append($0) }
    }

    func release() {
        released = true
        let waiters = releaseWaiters
        releaseWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }
}

private actor EntryRunner {
    private let executable: ExecutableIdentity
    private let draft: SceneV1
    private let revised: SceneV1
    private let gate: EntryGate?
    private var log: [ProviderPurpose] = []

    init(executable: ExecutableIdentity, draft: SceneV1, revised: SceneV1, gate: EntryGate? = nil) {
        self.executable = executable
        self.draft = draft
        self.revised = revised
        self.gate = gate
    }

    func run(_ claim: SceneApprovalBatch.Claim) async -> Result<ProviderSceneReply, ProviderFailure> {
        guard claim.consent.consume(for: claim.operation, executable: executable) else { return .failure(.denied) }
        claim.consent.reportSpawned()
        log.append(claim.operation.purpose)
        if claim.operation.purpose == .sceneDraft, let gate { await gate.wait() }
        let scene = claim.operation.purpose == .sceneRevise ? revised : draft
        return .success(ProviderSceneReply(operationID: claim.operation.id, payload: scene.canonicalBytes))
    }

    func purposes() -> [ProviderPurpose] { log }
}

private enum EntryFixture {
    static func scenes() -> (draft: SceneV1, revised: SceneV1) {
        let draft = SceneV1(style: .review, palette: ["#101010", "#F0F0F0"],
                            background: .init(top: "p0", bottom: "p0"),
                            nodes: [
                                .init(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "p0"),
                                .init(id: "title", kind: .text, x: 0.5, y: 0.2, slot: .productName,
                                      size: 0.08, color: "p0", align: .center, weight: .bold),
                            ])
        let revised = SceneV1(style: .review, palette: draft.palette,
                              background: draft.background,
                              nodes: [
                                .init(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "p0"),
                                .init(id: "title", kind: .text, x: 0.5, y: 0.2, slot: .productName,
                                      size: 0.08, color: "#FFFFFF", align: .center, weight: .bold),
                              ])
        return (draft, revised)
    }

    @MainActor static func settings(runner: EntryRunner, executable: ExecutableIdentity, root: URL,
                         defaults: UserDefaults) async throws -> (StudioSettings, ProviderRoute) {
        let route = try #require(ProviderRoute(provider: .claude, capability: .scene))
        let identity = ProviderCLIIdentity(executable: executable, version: "1.2.3")
        let status = ProviderRouteStatus(route: route, availability: .ready, reason: .none,
                                         version: identity.version, cliIdentity: identity)
        let client = ReviewProviderClient(
            plan: { _, _, _, _, _ in .failure(.denied) },
            still: { _, _, _, _ in .failure(.denied) },
            sceneApproval: { claim, _ in await runner.run(claim) })
        let settings = StudioSettings(defaults: defaults, discover: { [status] },
                                      providerStorage: root, providerClient: client)
        settings.acknowledgeTermsNotice()
        await settings.providers.refresh()
        settings.providers.setEnabled(true, for: route)
        settings.providers.setBillingAttestation(true, for: .claude)
        #expect(settings.providerAuthorization(for: route) != nil)
        return (settings, route)
    }

    @MainActor
    static func waitUntil(timeout: Duration = .seconds(5),
                          _ condition: @MainActor () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !condition() {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for document scene workflow state")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

@Suite @MainActor struct SceneShotEntryTests {
    /// Review-4 finding 2: the real document-window entry, approval sheet, follow-up, findings-empty state and
    /// accept are driven through one approved batch and one document commit.
    @Test func addSceneShotControlsDriveDeclineApproveFollowUpAndCommitThroughOneBatch() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let empty = StudioDocument()
            #expect(!SceneShotEntry.canAddShot(in: empty))
            let document = StudioDocument(package: try exportFixturePackage())
            let baseHead = try #require(document.head)
            #expect(SceneShotEntry.canAddShot(in: document))
            #expect(ReviewCommands.addSceneShotShortcut.key == "a")
            #expect(ReviewCommands.addSceneShotShortcut.modifiers == [.command, .shift])
            CamLanguage.$override.withValue(false) {
                #expect(studioText("Add Scene Shot") == "Add Scene Shot")
                #expect(studioText("Generate a scene for the first shot in the open cut.") ==
                        "Generate a scene for the first shot in the open cut.")
            }
            CamLanguage.$override.withValue(true) {
                #expect(studioText("Add Scene Shot") == "Thêm cảnh quay")
                #expect(studioText("Generate a scene for the first shot in the open cut.") ==
                        "Tạo cảnh cho đoạn quay đầu tiên trong bản dựng đang mở.")
            }

            let workspace = ReviewWorkspace()
            let session = ReviewSession()
            let exporter = ReviewExportController()
            let context = ReviewCommandContext(document: document, workspace: workspace, session: session, exporter: exporter)
            #expect(context.canAddSceneShot)
            let emptyContext = ReviewCommandContext(document: empty, workspace: ReviewWorkspace(), session: ReviewSession(), exporter: exporter)
            #expect(!emptyContext.canAddSceneShot)

            let name = "CamStudio.SceneShotEntry.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: root) }
            let executable = try #require(ExecutableIdentity.inspect(URL(filePath: "/bin/zsh")))
            let pair = EntryFixture.scenes()
            let runner = EntryRunner(executable: executable, draft: pair.draft, revised: pair.revised)
            let (settings, route) = try await EntryFixture.settings(runner: runner, executable: executable,
                                                                   root: root, defaults: defaults)

            let entry = SceneShotEntry()
            // Add Scene Shot (toolbar button and menu command call this same entry action).
            entry.addSceneShot(in: document, workspace: workspace, settings: settings)
            let declinedRequest = try #require(entry.request)
            #expect(declinedRequest.shotID == document.activeEpisode?.shots.first?.id)
            #expect(declinedRequest.baseRevisionID == baseHead.id)
            #expect(declinedRequest.route == route)
            #expect(declinedRequest.style == .review)
            #expect(declinedRequest.callCap == 3)
            #expect(await runner.purposes().isEmpty)
            // Approval sheet Decline control.
            entry.declineSceneApproval()
            #expect(entry.request == nil && entry.model == nil && entry.issue == nil)
            #expect(document.head?.id == baseHead.id)
            #expect(await runner.purposes().isEmpty)

            // Approval sheet Approve control creates one batch and one SceneShotModel owner.
            entry.addSceneShot(in: document, workspace: workspace, settings: settings)
            let request = try #require(entry.request)
            let batch = SceneApprovalBatch(approving: request)
            let model = try #require(entry.approveSceneApproval(batch, in: document, settings: settings))
            #expect(entry.request == nil)
            if let draftTask = entry.draftTask { await draftTask.value }
            #expect(await runner.purposes() == [.sceneDraft])
            #expect(batch.callsUsed == 1)
            #expect(model.phase == .ready)
            #expect(!model.findings.isEmpty)
            #expect(model.approval === batch)
            #expect(document.head?.id == baseHead.id)

            let undo = UndoManager()
            var acceptTask: Task<Void, Never>?
            let draftView = SceneShotView(model: model, language: .en,
                                          acceptedHead: { document.head?.id },
                                          onAccept: { scene in
                                              acceptTask = entry.acceptScene(scene, in: document, undo: undo, session: session)
                                          },
                                          onFollowUp: {
                                              _ = entry.followUpScene(in: document, settings: settings)
                                          })
            #expect(draftView.showsFindingsList)
            #expect(draftView.followUpAction?.title == "Revise Scene")
            #expect(draftView.followUpAction?.accessibilityLabel.contains("Revise scene from lint findings") == true)
            #expect(draftView.acceptAction?.identifier == "camstudio.sceneShot.accept")
            #expect(draftView.discardAction?.identifier == "camstudio.sceneShot.discard")

            // Optional follow-up control stays in the same approved batch.
            draftView.startFollowUp()
            try await EntryFixture.waitUntil {
                model.phase == .ready && model.findings.isEmpty && batch.callsUsed == 2
            }
            #expect(await runner.purposes() == [.sceneDraft, .sceneRevise])
            #expect(batch.callsUsed == 2)
            #expect(batch.callsRemaining == 1)
            #expect(session.sceneCallsUsed == 0)

            // Findings-empty state is rendered/accessibly labelled by the same wired view; Review-4 finding 12.
            let cleanView = SceneShotView(model: model, language: .en,
                                          acceptedHead: { document.head?.id },
                                          onAccept: { scene in
                                              acceptTask = entry.acceptScene(scene, in: document, undo: undo, session: session)
                                          },
                                          onFollowUp: {
                                              _ = entry.followUpScene(in: document, settings: settings)
                                          })
            #expect(cleanView.showsFindingsEmpty)
            #expect(cleanView.findingsEmptyText == "No scene findings.")
            #expect(cleanView.findingsEmptyAccessibilityLabel == "No scene findings")
            #expect(SceneShotView.findingsEmptyIdentifier == "camstudio.sceneShot.findingsEmpty")
            #expect(cleanView.followUpAction == nil)
            #expect(cleanView.acceptAction != nil)
            #expect(cleanView.discardAction != nil)

            cleanView.acceptScene()
            let commit = try #require(acceptTask)
            await commit.value
            #expect(session.sceneStatus == .accepted)
            #expect(model.acceptedScene == pair.revised)
            #expect(model.previewScene == pair.revised)
            #expect(model.candidate == nil)
            #expect(model.failure == nil)
            #expect(!model.isAccepting)
            #expect(batch.isClosed)
            #expect(batch.callsUsed == 2)
            #expect(await runner.purposes() == [.sceneDraft, .sceneRevise])
            let newHead = try #require(document.head)
            #expect(newHead.id != baseHead.id)
            #expect(newHead.parentID == baseHead.id)
            let acceptedShot = try #require(document.activeEpisode?.shots.first)
            #expect(acceptedShot.visual.template == .scene)
            #expect(acceptedShot.visual.layers.contains {
                if case let .scene(value) = $0 { value == pair.revised } else { false }
            })
            let digest = try #require(acceptedShot.renderAssetDigest)
            let bytes = try #require(document.package.media[digest])
            #expect(Asset.sha256(of: bytes) == digest)
        }
    }

    @Test func pendingPaneKeepsAddAndQueuedApprovalClosedUntilAcceptanceDrains() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let name = "CamStudio.PendingScene.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }
            let url = root.appending(path: "Pending.camstudio", directoryHint: .isDirectory)
            _ = try ProjectPackageIO.save(exportFixturePackage(), to: url, expecting: nil)
            let package = try ProjectPackageIO.read(from: url)
            let token = package.graph.project.saveToken
            let held = HeldCommitCoordinator()
            let document = StudioDocument(package: package, documentURL: url, coordinator: { held })
            try await document.apply(snapshot: .init(package: package, publicationToken: token,
                                                     openedToken: token, documentURL: url), previous: nil)
            let oldHead = try #require(document.head)
            let executable = try #require(ExecutableIdentity.inspect(URL(filePath: "/bin/zsh")))
            let pair = EntryFixture.scenes()
            let runner = EntryRunner(executable: executable, draft: pair.draft, revised: pair.revised)
            let (settings, _) = try await EntryFixture.settings(runner: runner, executable: executable,
                                                               root: root, defaults: defaults)
            let session = ReviewSession()
            let workspace = ReviewWorkspace()
            let commands = ReviewCommandContext(document: document, workspace: workspace, session: session,
                                                 exporter: ReviewExportController())
            let entry = SceneShotEntry()
            entry.addSceneShot(in: document, workspace: workspace, settings: settings)
            let firstRequest = try #require(entry.request)
            let model = try #require(entry.approveSceneApproval(SceneApprovalBatch(approving: firstRequest),
                                                                in: document, settings: settings))
            await entry.draftTask?.value
            try #require(model.candidate != nil)

            // Hold a valid second window's approval callback until the first pane is in its acceptance job.
            let secondEntry = SceneShotEntry()
            secondEntry.addSceneShot(in: document, workspace: workspace, settings: settings)
            let secondRequest = try #require(secondEntry.request)
            let secondBatch = SceneApprovalBatch(approving: secondRequest)
            let undo = UndoManager()
            var acceptance: Task<Void, Never>?
            let pane = SceneShotView(model: model, acceptedHead: { document.head?.id }, onAccept: { scene in
                acceptance = entry.acceptScene(scene, in: document, undo: undo, session: session)
            })
            pane.acceptScene()
            let job = try #require(acceptance)
            await held.waitForEntry()
            #expect(!commands.canAddSceneShot)
            entry.addSceneShot(in: document, workspace: workspace, settings: settings)
            #expect(entry.request == nil)
            #expect(secondEntry.approveSceneApproval(secondBatch, in: document, settings: settings) == nil)
            #expect(secondBatch.isClosed)
            #expect(secondBatch.callsUsed == 0)
            #expect(entry.model === model)
            #expect(pane.cancelAction != nil)

            pane.cancelSceneRequest()
            #expect(!commands.canAddSceneShot) // The held accessor still has to drain.
            #expect(pane.acceptAction == nil)
            #expect(pane.previewDescription == nil)
            held.release()
            await job.value
            #expect(commands.canAddSceneShot)
            #expect(await runner.purposes() == [.sceneDraft])
            #expect(document.head?.id == oldHead.id)
        }
    }

    /// Review-4 finding 2 cancellation: the embedded pane's Cancel control stops the held draft in the same
    /// approved batch, drops the late reply and leaves the accepted document untouched.
    @Test func addSceneShotCancelControlDropsLateDraftAndLeavesDocumentUnchanged() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let document = StudioDocument(package: try exportFixturePackage())
            let baseHead = try #require(document.head)
            let workspace = ReviewWorkspace()
            let name = "CamStudio.SceneShotEntryCancel.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: root) }
            let executable = try #require(ExecutableIdentity.inspect(URL(filePath: "/bin/zsh")))
            let pair = EntryFixture.scenes()
            let gate = EntryGate()
            let runner = EntryRunner(executable: executable, draft: pair.draft, revised: pair.revised, gate: gate)
            let (settings, _) = try await EntryFixture.settings(runner: runner, executable: executable,
                                                               root: root, defaults: defaults)

            let entry = SceneShotEntry()
            entry.addSceneShot(in: document, workspace: workspace, settings: settings)
            let request = try #require(entry.request)
            let batch = SceneApprovalBatch(approving: request)
            let model = try #require(entry.approveSceneApproval(batch, in: document, settings: settings))
            let view = SceneShotView(model: model, language: .en, acceptedHead: { document.head?.id })
            await gate.waitForEntry()
            #expect(model.phase == .loading)
            #expect(view.cancelAction?.identifier == "camstudio.sceneShot.cancel")
            #expect(view.cancelAction?.accessibilityLabel.contains("Cancel scene request") == true)
            view.cancelSceneRequest()
            #expect(model.failure == .cancelled)
            #expect(model.candidate == nil)
            await gate.release()
            if let draftTask = entry.draftTask { await draftTask.value }
            #expect(model.failure == .cancelled)
            #expect(model.candidate == nil)
            #expect(model.acceptedScene == nil)
            #expect(batch.isClosed)
            #expect(await runner.purposes() == [.sceneDraft])
            #expect(document.head?.id == baseHead.id)
            #expect(document.activeEpisode?.shots.first?.visual.template != .scene)
        }
    }

    /// D3: accepting an identical scene again is its own no-change outcome, not a stale head. The pane keeps the
    /// accepted picture, discards the candidate, leaves the document revision untouched, and shows/announces the
    /// exact localized no-change message in English and Vietnamese.
    @Test func identicalSceneReacceptKeepsAcceptedCutAndShowsLocalizedNoChange() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let document = StudioDocument(package: try exportFixturePackage())
            let workspace = ReviewWorkspace()
            let session = ReviewSession()
            let name = "CamStudio.SceneNoChange.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: name))
            defer { defaults.removePersistentDomain(forName: name) }
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: root) }
            let executable = try #require(ExecutableIdentity.inspect(URL(filePath: "/bin/zsh")))
            let pair = EntryFixture.scenes()
            let runner = EntryRunner(executable: executable, draft: pair.draft, revised: pair.revised)
            let (settings, _) = try await EntryFixture.settings(runner: runner, executable: executable,
                                                               root: root, defaults: defaults)
            let entry = SceneShotEntry()
            let undo = UndoManager()
            var acceptTask: Task<Void, Never>?

            // First scene acceptance commits one revision.
            entry.addSceneShot(in: document, workspace: workspace, settings: settings)
            let firstRequest = try #require(entry.request)
            let firstModel = try #require(entry.approveSceneApproval(SceneApprovalBatch(approving: firstRequest),
                                                                     in: document, settings: settings))
            await entry.draftTask?.value
            try #require(firstModel.candidate != nil)
            let firstView = SceneShotView(model: firstModel, language: .en, acceptedHead: { document.head?.id },
                                          onAccept: { scene in
                                              acceptTask = entry.acceptScene(scene, in: document, undo: undo, session: session)
                                          })
            firstView.acceptScene()
            await acceptTask?.value
            let acceptedHead = try #require(document.head)
            #expect(acceptedHead.id != firstRequest.baseRevisionID)
            let acceptedRevisionCount = document.package.graph.revisions.count
            let acceptedEpisode = try #require(document.activeEpisode)
            let acceptedShot = try #require(acceptedEpisode.shots.first)
            let acceptedDigest = acceptedShot.renderAssetDigest
            #expect(session.sceneStatus == .accepted)
            #expect(firstModel.failure == nil)

            // A second draft returns the already accepted scene.
            entry.addSceneShot(in: document, workspace: workspace, settings: settings)
            let secondRequest = try #require(entry.request)
            let secondModel = try #require(entry.approveSceneApproval(SceneApprovalBatch(approving: secondRequest),
                                                                      in: document, settings: settings))
            await entry.draftTask?.value
            #expect(secondModel.acceptedScene == pair.draft)
            try #require(secondModel.candidate != nil)
            acceptTask = nil
            let secondView = SceneShotView(model: secondModel, language: .en, acceptedHead: { document.head?.id },
                                           onAccept: { scene in
                                               acceptTask = entry.acceptScene(scene, in: document, undo: undo, session: session)
                                           })
            secondView.acceptScene()

            #expect(acceptTask == nil)
            #expect(session.sceneStatus == .noChange)
            #expect(!secondModel.isAccepting)
            #expect(secondModel.candidate == nil)
            #expect(secondModel.acceptedScene == pair.draft)
            #expect(secondModel.previewScene == pair.draft)
            #expect(secondModel.phase == .ready)
            #expect(secondModel.failure == .noChange)
            #expect(secondModel.attempt.outcome == .candidate)
            #expect(secondView.acceptAction == nil)
            #expect(secondView.discardAction == nil)
            #expect(secondView.cancelAction == nil)
            #expect(secondView.previewDescription == SceneDescription.describe(pair.draft)[.en])
            #expect(secondView.failureCard?.identifier == SceneShotView.failureIdentifier)
            #expect(secondView.failureCard?.reason == "This scene is already accepted. Nothing changed.")
            #expect(secondView.failureCard?.recovery.isEmpty == true)
            #expect(secondView.failureCard?.accessibilityLabel == "This scene is already accepted. Nothing changed.")
            #expect(secondView.noChangeAnnouncement == "This scene is already accepted. Nothing changed.")
            let viView = SceneShotView(model: secondModel, language: .vi)
            #expect(viView.failureCard?.reason == "Cảnh này đã được chấp nhận. Không có gì thay đổi.")
            #expect(viView.failureCard?.recovery.isEmpty == true)
            #expect(viView.failureCard?.accessibilityLabel == "Cảnh này đã được chấp nhận. Không có gì thay đổi.")
            #expect(viView.noChangeAnnouncement == "Cảnh này đã được chấp nhận. Không có gì thay đổi.")
            #expect(document.head?.id == acceptedHead.id)
            #expect(document.package.graph.revisions.count == acceptedRevisionCount)
            #expect(document.activeEpisode?.id == acceptedEpisode.id)
            #expect(document.activeEpisode?.shots.first?.renderAssetDigest == acceptedDigest)
            #expect(document.activeEpisode?.shots.first?.visual == acceptedShot.visual)
            #expect(await runner.purposes() == [.sceneDraft, .sceneDraft])
        }
    }
}
