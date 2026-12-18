import Foundation
import StudioCore
import StudioProviders
import Testing
@testable import StudioProviders
@testable import CamStudio

private enum Review4Fixture {
    static let route = ProviderRoute(provider: .claude, capability: .scene)!

    static func authorization(route: ProviderRoute = route) throws -> (identity: ProviderCLIIdentity, authorization: ProviderAuthorization) {
        let executable = try #require(ExecutableIdentity.inspect(URL(filePath: "/bin/zsh")))
        let identity = ProviderCLIIdentity(executable: executable, version: "1.2.3")
        return (identity, ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                paidFallbackDisabled: true, cliIdentity: identity))
    }

    static func package(brief: ProductBrief, canonFacts: [CanonFact] = [],
                        editions: [CutEdition], scene: SceneV1? = nil,
                        sceneValidation: ValidationReport? = nil) throws -> (package: ProjectPackage, episode: Episode) {
        let canonID = UUID()
        let episodeID = UUID()
        let ranges = [FrameRange(start: 0, end: 2), FrameRange(start: 2, end: 450), FrameRange(start: 450, end: 900)]
        var shots = ranges.map { range in
            Shot(id: UUID(), range: range,
                 visual: .init(template: .productCard, palette: .neutral, layers: [.accent, .productName]))
        }
        if let scene {
            shots[0] = Shot(id: shots[0].id, range: shots[0].range,
                            visual: .init(template: .scene, palette: .neutral, layers: [.scene(scene)], keyframes: []),
                            sceneValidation: sceneValidation)
        }
        let episode = Episode(id: episodeID, brief: brief, canonRevisionID: canonID, shots: shots, editions: editions)
        let rootID = UUID()
        let root = Revision(id: rootID, parentID: nil,
                            snapshot: .init(episodes: [], canonRevisionID: canonID, assetDigests: []))
        let base = ProjectPackage(
            graph: PackageGraph(project: Project(id: UUID(), headRevisionID: rootID, episodeIDs: []),
                                revisions: [root], episodes: [], canonRevisionIDs: [canonID], assets: []),
            media: [:], canon: [CanonRevision(id: canonID, facts: canonFacts)])
        return (try packageWithEpisode(episode, extending: base), episode)
    }

    static func scene(lineID: UUID? = nil, factID: UUID? = nil, y: Double = 0.5) -> SceneV1 {
        let slot: SceneTextSlot = lineID.map { .line($0.uuidString) } ?? .fact(factID!.uuidString)
        return SceneV1(style: .review, palette: ["#101010", "#F5F5F5"],
                       background: .init(top: "p0", bottom: "p0"),
                       nodes: [
                           .init(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "p0"),
                           .init(id: "claim", kind: .text, x: 0.5, y: y, slot: slot, size: 0.03,
                                 color: "p1", align: .center, weight: .regular),
                       ])
    }

    static func scenePackage(scene: SceneV1, sceneValidation: ValidationReport?,
                             factID: UUID) throws -> (package: ProjectPackage, episode: Episode) {
        let factLineID = UUID()
        let productLineID = UUID()
        let fact = ProductFact(id: factID, text: .init(en: "Warm light.", vi: "Ánh đèn ấm."))
        let brief = ProductBrief(text: "Review the Cam Flask.", productName: "Cam Flask", facts: [fact])
        let editions = [EditionLanguage.en, .vi].map { language in
            CutEdition(language: language, script: [
                .init(id: productLineID, text: brief.productName),
                .init(id: factLineID, text: fact.text[language], factID: factID),
            ])
        }
        return try package(brief: brief, editions: editions, scene: scene, sceneValidation: sceneValidation)
    }

    @MainActor
    static func prepare(session: ReviewSession, document: StudioDocument, shotID: UUID) throws -> ReviewSession.SceneProposal {
        let (identity, _) = try authorization()
        return try session.prepareScene(shotID: shotID, via: route, style: .review, identity: identity,
                                        language: .en, in: document)
    }

    @MainActor
    static func confirm(session: ReviewSession, proposal: ReviewSession.SceneProposal, scene: SceneV1,
                        in document: StudioDocument) async throws {
        let (_, authorization) = try authorization(route: proposal.request.route)
        let client = ReviewProviderClient(
            plan: { _, _, _, _, _ in .failure(.denied) },
            still: { _, _, _, _ in .failure(.denied) },
            sceneDraft: { operation, batch, auth, _ in
                guard batch.descriptor.draftOperation.id == operation.id, auth == authorization else {
                    return .failure(.denied)
                }
                return .success(scene)
            })
        let confirmed = session.confirmScene(proposal, in: document, client: client,
                                             activity: ProviderActivity(),
                                             authorize: { $0 == proposal.request.route ? authorization : nil })
        let job = try #require(confirmed)
        await job.value
    }
}

final class HeldCommitCoordinator: NSFileCoordinator, @unchecked Sendable {
    private let lock = NSLock()
    private var entered = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var accessor: ((Error?) -> Void)?

    func waitForEntry() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if entered {
                lock.unlock()
                continuation.resume()
            } else {
                waiters.append(continuation)
                lock.unlock()
            }
        }
    }

    override func coordinate(with intents: [NSFileAccessIntent], queue: OperationQueue,
                             byAccessor accessor: @escaping (Error?) -> Void) {
        lock.lock()
        self.accessor = accessor
        entered = true
        let pending = waiters
        waiters.removeAll()
        lock.unlock()
        for waiter in pending { waiter.resume() }
    }

    func release() {
        lock.lock()
        let stored = accessor
        accessor = nil
        lock.unlock()
        stored?(nil)
    }
}

@Suite @MainActor struct SceneReview4Tests {
    /// Finding 5: the failing asymmetrical bilingual fixture has distinct EN/VI line IDs for one fact,
    /// 30 characters in EN and 141 in VI, and a scene referencing the EN line ID. It must not become ready.
    @Test func distinctBilingualFactLinesWithLongViCannotBecomeReady() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let factID = UUID()
            let enLineID = UUID()
            let viLineID = UUID()
            let productLineID = UUID()
            let brief = ProductBrief(text: "Review the Cam Flask.", productName: "Cam Flask",
                                     facts: [.init(id: factID, text: .init(en: String(repeating: "A", count: 30),
                                                                           vi: String(repeating: "ế", count: 141)))])
            let editions = [
                CutEdition(language: .en, script: [
                    .init(id: productLineID, text: brief.productName),
                    .init(id: enLineID, text: brief.facts[0].text.en, factID: factID),
                ]),
                CutEdition(language: .vi, script: [
                    .init(id: productLineID, text: brief.productName),
                    .init(id: viLineID, text: brief.facts[0].text.vi, factID: factID),
                ]),
            ]
            let (package, episode) = try Review4Fixture.package(brief: brief, editions: editions)
            let document = StudioDocument(package: package)
            let shot = try #require(episode.shots.first)
            let session = ReviewSession()
            let scene = Review4Fixture.scene(lineID: enLineID)
            let proposal = try Review4Fixture.prepare(session: session, document: document, shotID: shot.id)
            #expect(!SceneValidator.validate(scene, context: proposal.request.context, mode: .draft).isPass)
            try await Review4Fixture.confirm(session: session, proposal: proposal, scene: scene, in: document)
            #expect(session.sceneStatus == .failure(.invalidOutput))
            #expect(session.sceneCandidate == nil)
            #expect(session.sceneValidation?.isPass == false)
            #expect(episode.sceneLineTexts[enLineID.uuidString] == nil)
        }
    }

    /// Finding 5: a line ID that appears only in the EN edition cannot satisfy the VI shipping edition.
    @Test func enOnlyLineIDCannotBecomeReady() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let factID = UUID()
            let enLineID = UUID()
            let productLineID = UUID()
            let fact = ProductFact(id: factID, text: .init(en: "Warm light.", vi: "Ánh đèn ấm."))
            let brief = ProductBrief(text: "Review the Cam Flask.", productName: "Cam Flask", facts: [fact])
            let editions = [
                CutEdition(language: .en, script: [
                    .init(id: productLineID, text: brief.productName),
                    .init(id: enLineID, text: fact.text.en, factID: factID),
                ]),
                CutEdition(language: .vi, script: [.init(id: productLineID, text: brief.productName)]),
            ]
            let (package, episode) = try Review4Fixture.package(brief: brief, editions: editions)
            let document = StudioDocument(package: package)
            let shot = try #require(episode.shots.first)
            let session = ReviewSession()
            let scene = Review4Fixture.scene(lineID: enLineID)
            let proposal = try Review4Fixture.prepare(session: session, document: document, shotID: shot.id)
            #expect(!SceneValidator.validate(scene, context: proposal.request.context, mode: .draft).isPass)
            try await Review4Fixture.confirm(session: session, proposal: proposal, scene: scene, in: document)
            #expect(session.sceneStatus == .failure(.invalidOutput))
            #expect(session.sceneCandidate == nil)
            #expect(session.sceneValidation?.issues.contains { $0.reason == .badReference } == true)
        }
    }

    /// Finding 5: asymmetrical bilingual fact text resolves through the shared pairing to Ready and Accept.
    @Test func asymmetricalBilingualFactLineBecomesReadyAndAccepts() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let factID = UUID()
            let lineID = UUID()
            let productLineID = UUID()
            let fact = ProductFact(id: factID, text: .init(en: "It holds 500 mL in one brew.",
                                                           vi: "Bình chứa được 500 mL cho một lần pha."))
            let brief = ProductBrief(text: "Review the Cam Flask.", productName: "Cam Flask", facts: [fact])
            let editions = [EditionLanguage.en, .vi].map { language in
                CutEdition(language: language, script: [
                    .init(id: productLineID, text: brief.productName),
                    .init(id: lineID, text: fact.text[language], factID: factID),
                ])
            }
            let (package, episode) = try Review4Fixture.package(brief: brief, editions: editions)
            let document = StudioDocument(package: package)
            let shot = try #require(episode.shots.first)
            let session = ReviewSession()
            let scene = Review4Fixture.scene(lineID: lineID)
            let proposal = try Review4Fixture.prepare(session: session, document: document, shotID: shot.id)
            #expect(episode.sceneTextSlots().lines[lineID.uuidString] == fact.text)
            try await Review4Fixture.confirm(session: session, proposal: proposal, scene: scene, in: document)
            #expect(session.sceneStatus == .ready)
            let candidate = try #require(session.sceneCandidate)
            #expect(candidate.validation.isPass)
            let accept = try #require(session.acceptSceneCandidate(candidate, in: document, undo: UndoManager(),
                                                                   studioActivity: StudioActivity()))
            await accept.value
            #expect(session.sceneStatus == .accepted)
            let accepted = try #require(document.activeEpisode?.shots.first)
            #expect(accepted.visual.template == .scene)
            #expect(accepted.sceneValidation == candidate.validation)
        }
    }

    /// Finding 5: local validation/lint use the same brief-plus-canon fact merge as export.
    @Test func sessionUsesBriefAndCanonFactMerge() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let briefFact = ProductFact(id: UUID(), text: .init(en: "Warm light.", vi: "Ánh đèn ấm."))
            let canonFact = ProductFact(id: UUID(), text: .init(en: "Three levels.", vi: "Ba mức sáng."))
            let lineID = UUID()
            let canonLineID = UUID()
            let productLineID = UUID()
            let brief = ProductBrief(text: "Review the Cam Flask.", productName: "Cam Flask", facts: [briefFact])
            let editions = [EditionLanguage.en, .vi].map { language in
                CutEdition(language: language, script: [
                    .init(id: productLineID, text: brief.productName),
                    .init(id: lineID, text: briefFact.text[language], factID: briefFact.id),
                    .init(id: canonLineID, text: canonFact.text[language], factID: canonFact.id),
                ])
            }
            let canon = CanonFact(id: canonFact.id, version: 1, status: .approved,
                                  value: .productClaim(key: "levels", text: canonFact.text), source: "Original claim")
            let (package, episode) = try Review4Fixture.package(brief: brief, canonFacts: [canon], editions: editions)
            let document = StudioDocument(package: package)
            let shot = try #require(episode.shots.first)
            let session = ReviewSession()
            let scene = Review4Fixture.scene(factID: briefFact.id)
            let proposal = try Review4Fixture.prepare(session: session, document: document, shotID: shot.id)
            #expect(Set(proposal.request.context.facts) == Set([briefFact.id.uuidString, canonFact.id.uuidString]))
            try await Review4Fixture.confirm(session: session, proposal: proposal, scene: scene, in: document)
            #expect(session.sceneStatus == .ready)
            #expect(session.sceneCandidate != nil)
        }
    }

    /// Finding 9: cancellation while file coordination is held before the commit accessor must not publish,
    /// and the rendering activity lease covers acceptance until completion.
    @Test func cancelDuringHeldCommitNeverPublishesAndHoldsRenderingLease() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let factID = UUID()
            let factLineID = UUID()
            let productLineID = UUID()
            let fact = ProductFact(id: factID, text: .init(en: "Warm light.", vi: "Ánh đèn ấm."))
            let brief = ProductBrief(text: "Review the Cam Flask.", productName: "Cam Flask", facts: [fact])
            let editions = [EditionLanguage.en, .vi].map { language in
                CutEdition(language: language, script: [
                    .init(id: productLineID, text: brief.productName),
                    .init(id: factLineID, text: fact.text[language], factID: factID),
                ])
            }
            let (base, _) = try Review4Fixture.package(brief: brief, editions: editions)
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }
            let url = root.appending(path: "Held.camstudio", directoryHint: .isDirectory)
            _ = try ProjectPackageIO.save(base, to: url, expecting: nil)
            let reopened = try ProjectPackageIO.read(from: url)
            let token = reopened.graph.project.saveToken
            let held = HeldCommitCoordinator()
            let document = StudioDocument(package: reopened, documentURL: url, coordinator: { held })
            try await document.apply(snapshot: .init(package: reopened, publicationToken: token,
                                                     openedToken: token, documentURL: url), previous: nil)
            let oldHead = try #require(document.head)
            let episode = try #require(document.activeEpisode)
            let shot = try #require(episode.shots.first)
            let session = ReviewSession()
            let scene = Review4Fixture.scene(factID: factID)
            let proposal = try Review4Fixture.prepare(session: session, document: document, shotID: shot.id)
            try await Review4Fixture.confirm(session: session, proposal: proposal, scene: scene, in: document)
            let candidate = try #require(session.sceneCandidate)
            let renderingActivity = StudioActivity()
            let providerActivity = ProviderActivity()
            let accept = try #require(session.acceptSceneCandidate(candidate, in: document, undo: UndoManager(),
                                                                    activity: providerActivity,
                                                                    studioActivity: renderingActivity))
            await held.waitForEntry()
            #expect(renderingActivity.isActive(.rendering))
            #expect(session.sceneStatus == .accepting)
            #expect(document.head?.id == oldHead.id)

            session.cancelSceneGeneration()
            #expect(session.sceneStatus == .failure(.cancelled))
            held.release()
            await accept.value
            #expect(document.head?.id == oldHead.id)
            #expect(document.package.graph.revisions.count == reopened.graph.revisions.count)
            #expect(document.activeEpisode?.shots.first?.visual.template != .scene)
            #expect(try ProjectPackageIO.read(from: url).graph.project.headRevisionID == oldHead.id)
            #expect(!renderingActivity.isActive(.rendering))
            #expect(!providerActivity.busy)
        }
    }

    private func savedHeldBase() throws -> (url: URL, reopened: ProjectPackage, oldScene: SceneV1,
                                           replacement: SceneV1) {
        let factID = UUID()
        let oldScene = Review4Fixture.scene(factID: factID)
        let replacement = Review4Fixture.scene(factID: factID, y: 0.35)
        let (base, _) = try Review4Fixture.scenePackage(scene: oldScene,
                                                        sceneValidation: ValidationReport(),
                                                        factID: factID)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let url = root.appending(path: "HeldPane.camstudio", directoryHint: .isDirectory)
        _ = try ProjectPackageIO.save(base, to: url, expecting: nil)
        return (url, try ProjectPackageIO.read(from: url), oldScene, replacement)
    }

    /// Review-6 finding 5: while coordination is held, the pane keeps the old accepted picture, exposes Cancel,
    /// and changes only when the session reports cancellation.
    @Test func paneCancelDuringHeldCommitKeepsOldPictureUntilCancelledOutcome() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let base = try savedHeldBase()
            defer { try? FileManager.default.removeItem(at: base.url.deletingLastPathComponent()) }
            let held = HeldCommitCoordinator()
            let token = base.reopened.graph.project.saveToken
            let document = StudioDocument(package: base.reopened, documentURL: base.url, coordinator: { held })
            try await document.apply(snapshot: .init(package: base.reopened, publicationToken: token,
                                                     openedToken: token, documentURL: base.url), previous: nil)
            let oldHead = try #require(document.head)
            let shot = try #require(document.activeEpisode?.shots.first)
            let session = ReviewSession()
            let model = SceneShotModel(shotID: shot.id, baseRevisionID: oldHead.id,
                                       style: .review, acceptedScene: base.oldScene)
            _ = try model.present(.init(scene: base.replacement, validation: .init()))
            let entry = SceneShotEntry(model: model)
            let undo = UndoManager()
            var acceptTask: Task<Void, Never>?
            let view = SceneShotView(model: model, language: .en,
                                     acceptedHead: { document.head?.id },
                                     onAccept: { scene in
                                         acceptTask = entry.acceptScene(scene, in: document, undo: undo,
                                                                        session: session)
                                     })
            view.acceptScene()
            let accept = try #require(acceptTask)
            await held.waitForEntry()
            #expect(session.sceneStatus == .accepting)
            #expect(model.isAccepting)
            #expect(model.acceptedScene == base.oldScene)
            #expect(model.previewScene == base.oldScene)
            #expect(model.candidate != nil)
            #expect(view.cancelAction?.identifier == "camstudio.sceneShot.cancel")
            #expect(view.acceptAction == nil)
            #expect(view.discardAction == nil)
            #expect(view.previewDescription == SceneDescription.describe(base.oldScene)[.en])
            #expect(document.head?.id == oldHead.id)

            view.cancelSceneRequest()
            #expect(session.sceneStatus == .failure(.cancelled))
            #expect(!model.isAccepting)
            #expect(model.acceptedScene == base.oldScene)
            #expect(model.previewScene == base.oldScene)
            #expect(model.failure == .cancelled)
            #expect(model.candidate == nil)
            #expect(view.acceptAction == nil)
            #expect(view.discardAction == nil)
            #expect(view.cancelAction == nil)
            #expect(view.previewDescription == SceneDescription.describe(base.oldScene)[.en])
            held.release()
            await accept.value
            #expect(model.acceptedScene == base.oldScene)
            #expect(model.previewScene == base.oldScene)
            #expect(model.failure == .cancelled)
            #expect(document.head?.id == oldHead.id)
            let reopened = try ProjectPackageIO.read(from: base.url)
            #expect(reopened.graph.project.headRevisionID == oldHead.id)
            #expect(reopened.episodes.values.first?.shots.first?.visual.layers.contains {
                if case let .scene(value) = $0 { value == base.oldScene } else { false }
            } == true)
        }
    }

    /// Run the Cancel handler on the same actor turn as publication, before the job can resume from coordination.
    @Test func paneCancelAfterAccessorInstalledRevisionKeepsCommittedOutcome() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let base = try savedHeldBase()
            defer { try? FileManager.default.removeItem(at: base.url.deletingLastPathComponent()) }
            let held = HeldCommitCoordinator()
            let token = base.reopened.graph.project.saveToken
            let document = StudioDocument(package: base.reopened, documentURL: base.url, coordinator: { held })
            try await document.apply(snapshot: .init(package: base.reopened, publicationToken: token,
                                                     openedToken: token, documentURL: base.url), previous: nil)
            let oldHead = try #require(document.head)
            let shot = try #require(document.activeEpisode?.shots.first)
            let session = ReviewSession()
            let model = SceneShotModel(shotID: shot.id, baseRevisionID: oldHead.id,
                                       style: .review, acceptedScene: base.oldScene)
            _ = try model.present(.init(scene: base.replacement))
            let entry = SceneShotEntry(model: model)
            let undo = UndoManager()
            var acceptTask: Task<Void, Never>?
            let view = SceneShotView(model: model, language: .en, acceptedHead: { document.head?.id },
                                     onAccept: { scene in
                                         acceptTask = entry.acceptScene(scene, in: document, undo: undo, session: session)
                                     })
            view.acceptScene()
            let accept = try #require(acceptTask)
            await held.waitForEntry()
            #expect(view.cancelAction != nil)
            held.release()
            #expect(document.head?.parentID == oldHead.id)
            view.cancelSceneRequest()
            #expect(session.sceneStatus == .accepted)
            #expect(model.previewScene == base.replacement)
            #expect(view.failureCard == nil)
            await accept.value
            #expect(model.acceptedScene == base.replacement)
            #expect(view.cancelAction == nil)
        }
    }

    /// Review-6 finding 5: a newer save token from another window makes the held acceptance end stale.
    /// The pane keeps the old accepted picture while pending and shows the session's stale outcome.
    @Test func paneHeldCommitKeepsOldPictureUntilStaleOutcome() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let base = try savedHeldBase()
            defer { try? FileManager.default.removeItem(at: base.url.deletingLastPathComponent()) }
            let held = HeldCommitCoordinator()
            let token = base.reopened.graph.project.saveToken
            let document = StudioDocument(package: base.reopened, documentURL: base.url, coordinator: { held })
            try await document.apply(snapshot: .init(package: base.reopened, publicationToken: token,
                                                     openedToken: token, documentURL: base.url), previous: nil)
            let oldHead = try #require(document.head)
            let shot = try #require(document.activeEpisode?.shots.first)
            let session = ReviewSession()
            let model = SceneShotModel(shotID: shot.id, baseRevisionID: oldHead.id,
                                       style: .review, acceptedScene: base.oldScene)
            _ = try model.present(.init(scene: base.replacement, validation: .init()))
            let entry = SceneShotEntry(model: model)
            let undo = UndoManager()
            var acceptTask: Task<Void, Never>?
            let view = SceneShotView(model: model, language: .en,
                                     acceptedHead: { document.head?.id },
                                     onAccept: { scene in
                                         acceptTask = entry.acceptScene(scene, in: document, undo: undo,
                                                                        session: session)
                                     })
            view.acceptScene()
            let accept = try #require(acceptTask)
            await held.waitForEntry()
            #expect(session.sceneStatus == .accepting)
            #expect(model.isAccepting)
            #expect(model.acceptedScene == base.oldScene)
            #expect(model.previewScene == base.oldScene)
            #expect(model.candidate != nil)
            #expect(view.cancelAction?.identifier == "camstudio.sceneShot.cancel")
            #expect(view.previewDescription == SceneDescription.describe(base.oldScene)[.en])

            // Another window saves a new token before the held accessor checks the manifest.
            let current = try ProjectPackageIO.read(from: base.url)
            _ = try ProjectPackageIO.save(current, to: base.url, expecting: token)
            held.release()
            await accept.value
            #expect(session.sceneStatus == .stale)
            #expect(!model.isAccepting)
            #expect(model.acceptedScene == base.oldScene)
            #expect(model.previewScene == base.oldScene)
            #expect(model.candidate == nil)
            #expect(model.failure == .staleHead)
            #expect(view.cancelAction == nil)
            #expect(view.previewDescription == SceneDescription.describe(base.oldScene)[.en])
            #expect(view.failureCard?.accessibilityLabel.contains(SceneFailure.staleHead.reasonText.en) == true)
            #expect(document.head?.id == oldHead.id)
            let reopened = try ProjectPackageIO.read(from: base.url)
            #expect(reopened.graph.project.headRevisionID == oldHead.id)
            #expect(reopened.episodes.values.first?.shots.first?.visual.layers.contains {
                if case let .scene(value) = $0 { value == base.oldScene } else { false }
            } == true)
        }
    }

    /// Finding 13: accepted scene validation is stored in the revision, survives reopen, and a missing or
    /// incompatible stored report is refused on reopen.
    @Test func acceptedSceneValidationPersistsAndIsCheckedOnReopen() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let factID = UUID()
            let factLineID = UUID()
            let productLineID = UUID()
            let fact = ProductFact(id: factID, text: .init(en: "Warm light.", vi: "Ánh đèn ấm."))
            let brief = ProductBrief(text: "Review the Cam Flask.", productName: "Cam Flask", facts: [fact])
            let editions = [EditionLanguage.en, .vi].map { language in
                CutEdition(language: language, script: [
                    .init(id: productLineID, text: brief.productName),
                    .init(id: factLineID, text: fact.text[language], factID: factID),
                ])
            }
            let (base, _) = try Review4Fixture.package(brief: brief, editions: editions)
            let document = StudioDocument(package: base)
            let shot = try #require(document.activeEpisode?.shots.first)
            let session = ReviewSession()
            let scene = Review4Fixture.scene(factID: factID)
            let proposal = try Review4Fixture.prepare(session: session, document: document, shotID: shot.id)
            try await Review4Fixture.confirm(session: session, proposal: proposal, scene: scene, in: document)
            let candidate = try #require(session.sceneCandidate)
            let accept = try #require(session.acceptSceneCandidate(candidate, in: document, undo: UndoManager(),
                                                                   studioActivity: StudioActivity()))
            await accept.value
            #expect(session.sceneStatus == .accepted)
            let acceptedEpisode = try #require(document.activeEpisode)
            let acceptedShot = try #require(acceptedEpisode.shots.first)
            #expect(acceptedShot.sceneValidation == candidate.validation)
            #expect(acceptedShot.renderAssetDigest != nil)

            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }
            let url = root.appending(path: "SceneValidation.camstudio", directoryHint: .isDirectory)
            _ = try ProjectPackageIO.save(document.package, to: url, expecting: nil)
            let reopened = try ProjectPackageIO.read(from: url)
            let reopenedHead = try #require(reopened.graph.revisions.first { $0.id == reopened.graph.project.headRevisionID })
            let reopenedRef = try #require(reopenedHead.snapshot.episodes.first)
            let reopenedEpisode = try #require(reopened.episodes[reopenedRef])
            let reopenedShot = try #require(reopenedEpisode.shots.first)
            #expect(reopenedShot.sceneValidation == candidate.validation)
            #expect(reopenedShot.visual == acceptedShot.visual)

            let episodeURL = url.appending(path: "episodes/\(reopenedRef.episodeID.uuidString.lowercased())/\(reopenedRef.revisionID.uuidString.lowercased()).json")
            let originalObject = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: episodeURL)) as? [String: Any])
            let originalShots = try #require(originalObject["shots"] as? [[String: Any]])
            #expect(originalShots.first?["sceneValidation"] != nil)
        }
    }

    /// Missing stored validation on a scene shot that passes is recomputed on open and stored on the next save.
    @Test func missingSceneValidationPassingShotIsStoredOnNextSave() throws {
        let factID = UUID()
        let (package, _) = try Review4Fixture.scenePackage(scene: Review4Fixture.scene(factID: factID),
                                                           sceneValidation: nil, factID: factID)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "LegacyPass.camstudio", directoryHint: .isDirectory)
        _ = try ProjectPackageIO.save(package, to: url, expecting: nil)
        let ref = try #require(package.graph.revisions.first { $0.id == package.graph.project.headRevisionID }?.snapshot.episodes.first)
        let episodeURL = url.appending(path: "episodes/\(ref.episodeID.uuidString.lowercased())/\(ref.revisionID.uuidString.lowercased()).json")
        func shotsJSON() throws -> [[String: Any]] {
            let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: episodeURL)) as? [String: Any])
            return try #require(object["shots"] as? [[String: Any]])
        }
        #expect(try shotsJSON().first?["sceneValidation"] == nil)
        let diskBeforeRead = try Data(contentsOf: episodeURL)
        let reopened = try ProjectPackageIO.read(from: url)
        #expect(try Data(contentsOf: episodeURL) == diskBeforeRead)
        let reopenedShot = try #require(reopened.episodes.first { $0.key.revisionID == ref.revisionID }?.value.shots.first)
        #expect(reopenedShot.sceneValidation == ValidationReport())
        let document = StudioDocument(package: reopened)
        #expect(document.sceneShotIssues.isEmpty)
        _ = try ProjectPackageIO.save(reopened, to: url, expecting: reopened.graph.project.saveToken)
        #expect(try shotsJSON().first?["sceneValidation"] != nil)
        let saved = try ProjectPackageIO.read(from: url)
        let savedShot = try #require(saved.episodes.first { $0.key.revisionID == ref.revisionID }?.value.shots.first)
        #expect(savedShot.sceneValidation == ValidationReport())
    }

    /// Missing stored validation on a failing scene still opens, marking only that shot invalid.
    @Test func missingSceneValidationFailingShotOpensWithOnlyThatShotInvalid() throws {
        let factID = UUID()
        let (package, episode) = try Review4Fixture.scenePackage(scene: Review4Fixture.scene(factID: UUID()),
                                                                sceneValidation: nil, factID: factID)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "LegacyFail.camstudio", directoryHint: .isDirectory)
        _ = try ProjectPackageIO.save(package, to: url, expecting: nil)
        let reopened = try ProjectPackageIO.read(from: url)
        let document = StudioDocument(package: reopened)
        let invalidShot = try #require(episode.shots.first)
        #expect(reopened.episodes.values.first { $0.id == episode.id }?.shots.first?.sceneValidation == nil)
        let issue = try #require(document.sceneShotIssues[invalidShot.id])
        guard case let .invalid(report) = issue else {
            return #expect(Bool(false), "expected invalid scene issue")
        }
        #expect(!report.isPass)
        #expect(report.issues.contains { $0.reason == .badReference })
        #expect(document.sceneShotIssues.count == 1)
        for shot in episode.shots.dropFirst() { #expect(document.sceneShotIssues[shot.id] == nil) }
        #expect(document.activeEpisode?.shots.count == episode.shots.count)
        #expect(!issue.reasonText(.en).isEmpty && !issue.reasonText(.vi).isEmpty)
        #expect(!issue.recoveryText(.en).isEmpty && !issue.recoveryText(.vi).isEmpty)
        _ = try ProjectPackageIO.save(reopened, to: url, expecting: reopened.graph.project.saveToken)
        let saved = try ProjectPackageIO.read(from: url)
        #expect(StudioDocument(package: saved).sceneShotIssues[invalidShot.id] != nil)
    }

    /// A present but tampered stored validation is refused on that shot without rejecting the package.
    @Test func presentIncompatibleSceneValidationMarksOnlyThatShotInvalid() throws {
        let factID = UUID()
        let (package, episode) = try Review4Fixture.scenePackage(scene: Review4Fixture.scene(factID: factID),
                                                                sceneValidation: ValidationReport(), factID: factID)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appending(path: "Tampered.camstudio", directoryHint: .isDirectory)
        _ = try ProjectPackageIO.save(package, to: url, expecting: nil)
        let ref = try #require(package.graph.revisions.first { $0.id == package.graph.project.headRevisionID }?.snapshot.episodes.first)
        let episodeURL = url.appending(path: "episodes/\(ref.episodeID.uuidString.lowercased())/\(ref.revisionID.uuidString.lowercased()).json")
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: episodeURL)) as? [String: Any])
        var shots = try #require(object["shots"] as? [[String: Any]])
        shots[0]["sceneValidation"] = ["issues": [["path": "nodes", "reason": "unknownKey"]]]
        var tampered = object
        tampered["shots"] = shots
        try JSONSerialization.data(withJSONObject: tampered, options: [.sortedKeys]).write(to: episodeURL, options: .atomic)

        let reopened = try ProjectPackageIO.read(from: url)
        let document = StudioDocument(package: reopened)
        let reopenedEpisode = try #require(reopened.episodes.values.first { $0.id == episode.id })
        let stored = try #require(reopenedEpisode.shots.first?.sceneValidation)
        #expect(!stored.isPass)
        #expect(stored.issues.first?.reason == .unknownKey)
        let invalidShot = try #require(episode.shots.first)
        #expect(document.sceneShotIssues[invalidShot.id] == .storedValidationMismatch)
        #expect(document.sceneShotIssues.count == 1)
        for shot in episode.shots.dropFirst() { #expect(document.sceneShotIssues[shot.id] == nil) }
        #expect(document.activeEpisode?.shots.count == episode.shots.count)
        let issue = try #require(document.sceneShotIssues[invalidShot.id])
        #expect(issue.reasonText(.en).contains(SceneFailure.storedValidationMismatch.reasonText.en))
        #expect(!issue.reasonText(.vi).isEmpty && issue.reasonText(.vi) != issue.reasonText(.en))
        #expect(!issue.recoveryText(.vi).isEmpty)
        #expect(ReviewExportController().readiness(in: document, workspace: ReviewWorkspace()) == .blocked(.invalidCut))
        #expect(ReviewWorkspace().exportRequest(in: document) == nil)
    }

    @Test(arguments: [
        #"{"issues":[{"reason":"obsoleteReason","path":"nodes"}]}"#,
        #"{"issues":[{"reason":"obsoleteReason","path":"nodes","details":{"scene":{"_0":{"version":2}}}}]}"#,
        #"{"issues": [ {"reason":"obsoleteReason","path":"nodes","limit":18446744073709551617} ] }"#,
        #"{"issues":[{"reason":"obsoleteReason","path":"nodes","limit":1e400}]}"#,
    ]) func unreadableReportOpensAndResavesExactBytes(report: String) throws {
        try withUnreadableValidation(report) { url, episodeURL, ref in
            let reopened = try ProjectPackageIO.read(from: url)
            let episode = try #require(reopened.episodes[ref])
            let shot = try #require(episode.shots.first)
            #expect(shot.sceneValidation == nil)
            #expect(StudioDocument(package: reopened).sceneShotIssues == [shot.id: .storedValidationMismatch])
            _ = try ProjectPackageIO.save(reopened, to: url, expecting: reopened.graph.project.saveToken)
            #expect(try String(contentsOf: episodeURL, encoding: .utf8).contains("\"sceneValidation\":\(report)"))
            let readAgain = try ProjectPackageIO.read(from: url)
            #expect(readAgain.episodes[ref] == episode)
            #expect(StudioDocument(package: readAgain).sceneShotIssues == [shot.id: .storedValidationMismatch])
        }
    }

    @Test func changingOnlyWideIntegerInUnreadableReportRejectsSave() throws {
        let limit = "18446744073709551617"
        let report = #"{"issues":[{"reason":"obsoleteReason","path":"nodes","limit":\#(limit)}]}"#
        try withUnreadableValidation(report) { url, episodeURL, _ in
            let reopened = try ProjectPackageIO.read(from: url)
            let bytes = try String(contentsOf: episodeURL, encoding: .utf8)
            let changed = bytes.replacingOccurrences(of: limit, with: "18446744073709551618")
            try #require(changed != bytes)
            try Data(changed.utf8).write(to: episodeURL, options: .atomic)
            #expect(throws: ProjectValidationError.acceptedHistoryChanged) {
                try ProjectPackageIO.save(reopened, to: url, expecting: reopened.graph.project.saveToken)
            }
            #expect(try ProjectPackageIO.manifestCoordinated(at: url) == reopened.graph.project)
            #expect(try Data(contentsOf: episodeURL) == Data(changed.utf8))
        }
    }

    private func withUnreadableValidation(_ report: String, _ check: (URL, URL, EpisodeReference) throws -> Void) throws {
        try withPackageDirectory { root in
            let factID = UUID()
            let (package, _) = try Review4Fixture.scenePackage(scene: Review4Fixture.scene(factID: factID),
                                                               sceneValidation: ValidationReport(), factID: factID)
            let url = root.appending(path: "UnknownReason.camstudio", directoryHint: .isDirectory)
            _ = try ProjectPackageIO.save(package, to: url, expecting: nil)
            let ref = try #require(package.episodes.keys.first)
            let episodeURL = url.appending(path: "episodes/\(ref.episodeID.uuidString.lowercased())/\(ref.revisionID.uuidString.lowercased()).json")
            let bytes = try String(contentsOf: episodeURL, encoding: .utf8)
            let field = #""sceneValidation":{"issues":[]}"#
            try #require(bytes.contains(field))
            try Data(bytes.replacingOccurrences(of: field, with: "\"sceneValidation\":\(report)").utf8)
                .write(to: episodeURL, options: .atomic)
            try check(url, episodeURL, ref)
        }
    }

    /// Finding 4: repairing the active head clears the older revision's issue; undo restores it and redo clears it again.
    @Test func repairedHeadIsNotBlockedByInvalidOlderRevision() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let base = try exportFixturePackage()
            let ref = try #require(base.graph.revisions.first { $0.id == base.graph.project.headRevisionID }?.snapshot.episodes.first)
            let episode = try #require(base.episodes[ref])
            let originalShot = try #require(episode.shots.first)
            let failingScene = Review4Fixture.scene(factID: UUID())
            var shots = episode.shots
            shots[0] = Shot(id: originalShot.id, range: originalShot.range,
                            visual: .init(template: .scene, palette: originalShot.visual.palette,
                                          layers: [.scene(failingScene)],
                                          keyframes: failingScene.cameraKeyframes(frameCount: originalShot.range.end - originalShot.range.start)),
                            sceneValidation: nil)
            let failing = Episode(id: episode.id, brief: episode.brief, canonRevisionID: episode.canonRevisionID,
                                  shots: shots, editions: episode.editions)
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }
            let url = root.appending(path: "LegacyFail.camstudio", directoryHint: .isDirectory)
            _ = try ProjectPackageIO.save(try packageWithEpisode(failing, extending: base), to: url, expecting: nil)
            let reopened = try ProjectPackageIO.read(from: url)
            let document = StudioDocument(package: reopened)
            let shotID = originalShot.id
            let workspace = ReviewWorkspace()
            workspace.language = .en
            let exporter = ReviewExportController()
            #expect(document.sceneShotIssues[shotID] != nil)
            #expect(exporter.readiness(in: document, workspace: workspace) == .blocked(.invalidCut))
            #expect(workspace.exportRequest(in: document) == nil)

            let session = ReviewSession()
            let proposal = try Review4Fixture.prepare(session: session, document: document, shotID: shotID)
            let replacement = SceneV1(style: .review, palette: ["#101010", "#F5F5F5"],
                                      background: .init(top: "p0", bottom: "p0"),
                                      nodes: [
                                          .init(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "p0"),
                                          .init(id: "name", kind: .text, x: 0.5, y: 0.5, slot: .productName,
                                                size: 0.03, color: "p1", align: .center, weight: .regular),
                                      ])
            try await Review4Fixture.confirm(session: session, proposal: proposal, scene: replacement, in: document)
            let candidate = try #require(session.sceneCandidate)
            let undo = UndoManager()
            undo.groupsByEvent = false
            undo.beginUndoGrouping()
            let accept = try #require(session.acceptSceneCandidate(candidate, in: document, undo: undo,
                                                                   studioActivity: StudioActivity()))
            await accept.value
            undo.endUndoGrouping()
            #expect(session.sceneStatus == .accepted)
            #expect(document.activeEpisode?.shots.first?.id == shotID)
            #expect(document.sceneShotIssues.isEmpty)
            guard case .ready = exporter.readiness(in: document, workspace: workspace) else {
                return #expect(Bool(false), "expected repaired head to be export ready")
            }
            #expect(workspace.exportRequest(in: document) != nil)
            #expect(document.package.episodes[ref]?.shots.first?.sceneValidation == nil)

            undo.undo()
            #expect(document.head?.id == reopened.graph.project.headRevisionID)
            #expect(document.sceneShotIssues[shotID] != nil)
            #expect(exporter.readiness(in: document, workspace: workspace) == .blocked(.invalidCut))
            #expect(workspace.exportRequest(in: document) == nil)

            undo.redo()
            #expect(document.head?.id != reopened.graph.project.headRevisionID)
            #expect(document.sceneShotIssues.isEmpty)
            guard case .ready = exporter.readiness(in: document, workspace: workspace) else {
                return #expect(Bool(false), "expected redone repair to be export ready")
            }
            #expect(workspace.exportRequest(in: document) != nil)
        }
    }
}
