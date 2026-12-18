import Foundation
import StudioCore
import StudioProviders
import Testing
@testable import CamStudio
@testable import StudioProviders

@Suite @MainActor struct ReviewSessionTests {
    @Test func consentDisclosesTheExactTextAndOnlySelectedInputs() async throws {
        let (document, workspace) = try prepared()
        let episode = try #require(document.activeEpisode)
        let session = ReviewSession()
        let provider = try #require(ProviderRoute(provider: .claude, capability: .text))
        let pending = try session.preparePlan(via: provider, visuals: .photosAndGraphics, selectedPhotos: [], in: document)
        #expect(pending.operation.prompt.contains(episode.brief.text))
        #expect(pending.operation.prompt.contains(episode.id.uuidString))
        #expect(pending.operation.prompt.contains("same id in the en and vi editions"))
        #expect(pending.operation.attachmentDigests.isEmpty)
        #expect(document.activeEpisode == episode)
        let plan = candidate(for: episode)
        let transport = ReviewProviderClient(plan: { operation, _, _, authorization, _ in
            #expect(operation == pending.operation)
            #expect(authorization.route == pending.operation.route)
            return .success(plan)
        }, still: { _, _, _, _ in
            Issue.record("Photo/native choice must not call the still route")
            return .failure(.denied)
        })
        let task = session.confirm(pending, in: document, undo: UndoManager(), client: transport,
                                   activity: ProviderActivity(), authorize: { $0 == provider ? fixtureProviderAuthorization($0) : nil })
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
        let client = ReviewProviderClient(plan: { _, _, _, _, _ in
            Issue.record("Blocked route must not start")
            return .failure(.denied)
        }, still: { _, _, _, _ in .failure(.denied) })
        let task = session.confirm(pending, in: document, undo: UndoManager(), client: client,
                                   activity: ProviderActivity(), authorize: { _ in nil })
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
        let client = ReviewProviderClient(plan: { _, _, _, _, _ in
            Issue.record("A refused Codex still must not silently switch to planning")
            return .failure(.denied)
        }, still: { operation, _, authorization, _ in
            #expect(operation == pending.operation)
            #expect(authorization.route == pending.operation.route)
            return .failure(.refused)
        })
        let activity = ProviderActivity()
        let task = session.confirm(pending, in: document, undo: undo, client: client,
                                   activity: activity, authorize: fixtureProviderAuthorization)
        await (try #require(task)).value
        #expect(session.status == .failure(.refused))
        #expect(document.activeEpisode == accepted)
        let replay = session.confirm(pending, in: document, undo: undo, client: client,
                                     activity: activity, authorize: fixtureProviderAuthorization)
        #expect(replay == nil)
    }

    @Test(arguments: [ProviderCapability.text, .still])
    func productionProviderRequiresEveryGateAndForwardsAuthorization(capability: ProviderCapability) async throws {
        let vendor: ProviderVendor = capability == .text ? .claude : .codex
        let route = try #require(ProviderRoute(provider: vendor, capability: capability))
        let (document, _) = try prepared()
        let undo = UndoManager()
        let episode = try #require(document.activeEpisode)
        if capability == .still {
            try document.accept(packageWithEpisode(candidate(for: episode), extending: document.package), undoManager: undo)
        }

        let name = "CamStudio.ProviderDispatch.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: root)
        }
        let file = root.appending(path: "unsigned-offline-fixture")
        try Data("unsigned offline fixture".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        let token = ProviderCLIIdentity(executable: try #require(ExecutableIdentity.inspect(file)), version: "9.9.9")
        let expected = ProviderAuthorization(route: route, termsRead: true, enabled: true, paidFallbackDisabled: true,
                                             cliIdentity: token)
        let runner = AuthorizationRecorder()
        let client = ReviewProviderClient(plan: { operation, consent, _, authorization, _ in
            #expect(operation.purpose == .plan)
            await runner.record(authorization, consent: consent, operation: operation)
            return .failure(.refused)
        }, still: { operation, consent, authorization, _ in
            #expect(operation.purpose == .still)
            await runner.record(authorization, consent: consent, operation: operation)
            return .failure(.refused)
        })
        func settingsWithStatus(_ status: ProviderRouteStatus) async -> StudioSettings {
            let settings = StudioSettings(defaults: defaults, discover: { [status] }, providerStorage: root, providerClient: client)
            await settings.providers.refresh()
            return settings
        }
        let settings = await settingsWithStatus(.init(route: route, availability: .ready, reason: .none,
                                                      version: token.version, cliIdentity: token))
        let session = ReviewSession()

        func propose() throws -> ReviewSession.Proposal {
            if capability == .still { return try session.prepareStill(in: document) }
            return try session.preparePlan(via: route, visuals: .photosAndGraphics, selectedPhotos: [], in: document)
        }
        func checkRefusal(using settings: StudioSettings) async throws {
            let task = session.confirm(try propose(), in: document, undo: undo, settings: settings)
            #expect(task == nil)
            await task?.value
            #expect(session.status == .failure(.notCleared))
            #expect(await runner.authorizations.isEmpty)
        }

        settings.providers.setEnabled(true, for: route)
        settings.providers.setBillingAttestation(true, for: vendor)
        try await checkRefusal(using: settings) // Terms not acknowledged.
        settings.acknowledgeTermsNotice()
        settings.providers.setEnabled(false, for: route)
        try await checkRefusal(using: settings) // Toggle off.
        settings.providers.setEnabled(true, for: route)
        settings.providers.setBillingAttestation(false, for: vendor)
        settings.providers.setBillingAttestation(true, for: vendor == .codex ? .claude : .codex)
        try await checkRefusal(using: settings) // Another vendor's attestation is insufficient.
        settings.providers.setBillingAttestation(true, for: vendor)

        let unqualified = await settingsWithStatus(.init(route: route, availability: .detected, reason: .qualificationMissing,
                                                         version: token.version, cliIdentity: token))
        try await checkRefusal(using: unqualified)
        let noIdentity = await settingsWithStatus(.init(route: route, availability: .ready, reason: .none, version: token.version))
        try await checkRefusal(using: noIdentity)

        let work = session.confirm(try propose(), in: document, undo: undo, settings: settings)
        await (try #require(work)).value
        #expect(session.status == .failure(.refused))
        #expect(await runner.authorizations == [expected])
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
        let client = ReviewProviderClient(plan: { _, _, _, _, _ in await drain.plan(plan) }, still: { _, _, _, _ in .failure(.denied) })
        let activity = ProviderActivity()
        let undo = UndoManager()
        let task = session.confirm(pending, in: document, undo: undo, client: client,
                                   activity: activity, authorize: fixtureProviderAuthorization)
        let job = try #require(task)
        await drain.waitForEntry()
        let anotherWindow = ReviewSession()
        let second = try anotherWindow.preparePlan(via: route, visuals: .photosAndGraphics, selectedPhotos: [], in: document)
        let secondTask = anotherWindow.confirm(second, in: document, undo: undo, client: client,
                                              activity: activity, authorize: fixtureProviderAuthorization)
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
        let lineID = UUID()
        let editions = [EditionLanguage.en, .vi].map { CutEdition(language: $0, script: [.init(id: lineID, text: episode.brief.productName)]) }
        return Episode(id: episode.id, brief: episode.brief, canonRevisionID: episode.canonRevisionID, shots: shots, editions: editions)
    }
}

func fixtureProviderAuthorization(_ route: ProviderRoute) -> ProviderAuthorization {
    ProviderAuthorization(route: route, termsRead: true, enabled: true, paidFallbackDisabled: true)
}

private actor AuthorizationRecorder {
    private(set) var authorizations: [ProviderAuthorization] = []

    func record(_ authorization: ProviderAuthorization, consent: ProviderConsent, operation: ProviderOperation) {
        authorizations.append(authorization)
        #expect(consent.consume(for: operation))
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
