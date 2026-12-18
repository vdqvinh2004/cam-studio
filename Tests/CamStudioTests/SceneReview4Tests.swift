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
                        editions: [CutEdition]) throws -> (package: ProjectPackage, episode: Episode) {
        let canonID = UUID()
        let episodeID = UUID()
        let ranges = [FrameRange(start: 0, end: 2), FrameRange(start: 2, end: 450), FrameRange(start: 450, end: 900)]
        let shots = ranges.map { range in
            Shot(id: UUID(), range: range,
                 visual: .init(template: .productCard, palette: .neutral, layers: [.accent, .productName]))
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

    static func scene(lineID: UUID? = nil, factID: UUID? = nil) -> SceneV1 {
        let slot: SceneTextSlot = lineID.map { .line($0.uuidString) } ?? .fact(factID!.uuidString)
        return SceneV1(style: .review, palette: ["#101010", "#F5F5F5"],
                       background: .init(top: "p0", bottom: "p0"),
                       nodes: [
                           .init(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "p0"),
                           .init(id: "claim", kind: .text, x: 0.5, y: 0.5, slot: slot, size: 0.03,
                                 color: "p1", align: .center, weight: .regular),
                       ])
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

private final class HeldCommitCoordinator: NSFileCoordinator, @unchecked Sendable {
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
            let originalJSON = try Data(contentsOf: episodeURL)
            let originalObject = try #require(JSONSerialization.jsonObject(with: originalJSON) as? [String: Any])
            let originalShots = try #require(originalObject["shots"] as? [[String: Any]])
            #expect(originalShots.first?["sceneValidation"] != nil)

            var missingValidation = originalObject
            missingValidation["shots"] = originalShots.map { shot -> [String: Any] in
                var copy = shot
                copy.removeValue(forKey: "sceneValidation")
                return copy
            }
            try JSONSerialization.data(withJSONObject: missingValidation, options: [.sortedKeys]).write(to: episodeURL, options: .atomic)
            #expect(throws: ProjectPackageIO.Issue.invalidLayout) { _ = try ProjectPackageIO.read(from: url) }

            var incompatibleValidation = originalObject
            incompatibleValidation["shots"] = originalShots.map { shot -> [String: Any] in
                var copy = shot
                if copy["sceneValidation"] != nil {
                    copy["sceneValidation"] = ["issues": [["path": "nodes", "reason": "unknownKey"]]]
                }
                return copy
            }
            try JSONSerialization.data(withJSONObject: incompatibleValidation, options: [.sortedKeys]).write(to: episodeURL, options: .atomic)
            #expect(throws: ProjectPackageIO.Issue.invalidLayout) { _ = try ProjectPackageIO.read(from: url) }
        }
    }
}
