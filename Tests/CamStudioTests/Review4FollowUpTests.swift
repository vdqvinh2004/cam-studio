import Darwin
import Foundation
import StudioCore
import StudioProviders
import Testing
@testable import StudioProviders
@testable import CamStudio

private enum Review4SceneFixture {
    static func cleanScene() -> SceneV1 {
        SceneV1(style: .review, palette: ["#101010", "#F0F0F0"],
                background: .init(top: "#101010", bottom: "#202020"),
                nodes: [
                    .init(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "p0"),
                    .init(id: "title", kind: .text, x: 0.5, y: 0.2, slot: .productName,
                          size: 0.08, color: "#FFFFFF", align: .center, weight: .bold),
                ])
    }

    static func invalidScene() -> SceneV1 {
        SceneV1(style: .review, palette: ["#101010", "#E08020"],
                background: .init(top: "#101010", bottom: "#202020"),
                nodes: [
                    .init(id: "title", kind: .text, x: 0.5, y: 0.2, slot: .productName,
                          size: 0.08, color: "#FFFFFF", align: .center, weight: .bold),
                    .init(id: "BAD", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "p0"),
                ])
    }

    static func json(_ scene: SceneV1) -> String {
        String(decoding: scene.canonicalBytes, as: UTF8.self)
    }

    static func version2JSON(_ scene: SceneV1) throws -> String {
        let object = try #require(JSONSerialization.jsonObject(with: scene.canonicalBytes) as? [String: Any])
        var changed = object
        changed["version"] = 2
        return String(decoding: try JSONSerialization.data(withJSONObject: changed,
                                                           options: [.sortedKeys, .withoutEscapingSlashes]),
                      as: UTF8.self)
    }

}

@MainActor
private func review4Setup(route: ProviderRoute, identity: ProviderCLIIdentity) throws
    -> (document: StudioDocument, session: ReviewSession, proposal: ReviewSession.SceneProposal, shotID: UUID) {
    let document = StudioDocument(package: try exportFixturePackage())
    let session = ReviewSession()
    let workspace = ReviewWorkspace()
    let episode = try #require(document.activeEpisode)
    let shot = try #require(episode.shots.first)
    let proposal = try workspace.prepareScene(shotID: shot.id, via: route, identity: identity,
                                              style: .review, in: document, session: session)
    return (document, session, proposal, shot.id)
}

@MainActor
private func review4Setup(_ fixture: OfflineSceneCLI) throws
    -> (document: StudioDocument, session: ReviewSession, proposal: ReviewSession.SceneProposal, shotID: UUID) {
    try review4Setup(route: fixture.route, identity: fixture.identity)
}

@Suite @MainActor struct Review4FollowUpTests {
    /// Finding 6: a module-visible follow-up call cannot send unsolicited repair text or substitute the prior reply.
    @Test func unsolicitedAndSubstitutedFollowUpsNeverReachTheRunner() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let clean = Review4SceneFixture.cleanScene()

            let cleanFixture = try await OfflineSceneCLI.make(draft: Review4SceneFixture.json(clean))
            defer { cleanFixture.clean() }
            let firstSetup = try review4Setup(cleanFixture)
            let firstLog = Review4OperationLog()
            let firstClient = cleanFixture.client(firstLog)
            let firstAuthorization = firstSetup.proposal.batch.descriptor.route == cleanFixture.route
                ? cleanFixture.authorization : nil
            let firstTask = firstSetup.session.confirmScene(firstSetup.proposal, in: firstSetup.document,
                                                            client: firstClient, activity: ProviderActivity(),
                                                            authorize: { _ in firstAuthorization })
            let first = try #require(firstTask)
            await first.value
            #expect(firstSetup.session.sceneStatus == .ready)
            #expect(firstSetup.session.sceneFollowUpKind == nil)

            let unsolicited = firstSetup.session.confirmSceneFollowUp(firstSetup.proposal, kind: .sceneRepair,
                                                                      previousScene: "unapproved extra project text",
                                                                      in: firstSetup.document, client: firstClient,
                                                                      activity: ProviderActivity(),
                                                                      authorize: { _ in firstAuthorization })
            #expect(unsolicited == nil)
            #expect(firstSetup.session.followUpScene(firstSetup.proposal, in: firstSetup.document, client: firstClient,
                                                      activity: ProviderActivity(),
                                                      authorize: { _ in firstAuthorization }) == nil)
            #expect(firstLog.operations.map(\.purpose) == [.sceneDraft])
            #expect(cleanFixture.sceneCallCount() == 1)

            // A locally invalid draft makes repair due, but a substituted previous reply is still refused.
            let invalid = Review4SceneFixture.invalidScene()
            let invalidFixture = try await OfflineSceneCLI.make(draft: Review4SceneFixture.json(invalid),
                                                                 repair: Review4SceneFixture.json(clean))
            defer { invalidFixture.clean() }
            let secondSetup = try review4Setup(invalidFixture)
            let secondLog = Review4OperationLog()
            let secondClient = invalidFixture.client(secondLog)
            let secondAuthorization = invalidFixture.authorization
            let secondDraftTask = secondSetup.session.confirmScene(secondSetup.proposal, in: secondSetup.document,
                                                                    client: secondClient, activity: ProviderActivity(),
                                                                    authorize: { _ in secondAuthorization })
            let secondDraft = try #require(secondDraftTask)
            await secondDraft.value
            #expect(secondSetup.session.sceneFollowUpKind == .repair)
            let substituted = secondSetup.session.confirmSceneFollowUp(secondSetup.proposal, kind: .sceneRepair,
                                                                       previousScene: "unapproved extra project text",
                                                                       in: secondSetup.document, client: secondClient,
                                                                       activity: ProviderActivity(),
                                                                       authorize: { _ in secondAuthorization })
            #expect(substituted == nil)
            #expect(secondLog.operations.map(\.purpose) == [.sceneDraft])

            let repairTask = secondSetup.session.followUpScene(secondSetup.proposal, in: secondSetup.document,
                                                               client: secondClient, activity: ProviderActivity(),
                                                               authorize: { _ in secondAuthorization })
            let repair = try #require(repairTask)
            await repair.value
            #expect(secondSetup.session.sceneStatus == .ready)
            #expect(secondLog.operations.map(\.purpose) == [.sceneDraft, .sceneRepair])
            let draftOperation = secondLog.operations[0]
            let repairOperation = secondLog.operations[1]
            #expect(repairOperation.followUpBinding == SceneFollowUpBinding(
                priorOperationID: draftOperation.id,
                priorReplyDigest: Asset.sha256(of: invalid.canonicalBytes),
                draftOperationID: secondSetup.proposal.batch.descriptor.draftOperation.id))
            let encodedPrevious = String(decoding: try JSONEncoder().encode(Review4SceneFixture.json(invalid)),
                                         as: UTF8.self)
            #expect(repairOperation.prompt.contains(encodedPrevious))
            #expect(repairOperation.prompt.contains("unapproved extra project text") == false)
            #expect(invalidFixture.sceneCallCount() == 2)
        }
    }

    /// Finding 7: a bounded version-2 terminal scene reply is preserved for repair inside the same batch,
    /// while a transcript-level refusal stays closed and cannot start a follow-up.
    @Test func rejectedAnswerReplyTakesRepairPathWithinBatch() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let clean = Review4SceneFixture.cleanScene()
            let version2 = try Review4SceneFixture.version2JSON(clean)
            let fixture = try await OfflineSceneCLI.make(draft: version2, repair: Review4SceneFixture.json(clean))
            defer { fixture.clean() }
            let setup = try review4Setup(fixture)
            let log = Review4OperationLog()
            let client = fixture.client(log)
            let draftTask = setup.session.confirmScene(setup.proposal, in: setup.document, client: client,
                                                       activity: ProviderActivity(),
                                                       authorize: { $0 == fixture.route ? fixture.authorization : nil })
            let draft = try #require(draftTask)
            await draft.value
            if case .failure(.invalidOutput) = setup.session.sceneStatus {} else {
                Issue.record("Expected rejected answer failure, got \(setup.session.sceneStatus)")
            }
            #expect(setup.session.sceneCandidate == nil)
            #expect(setup.session.sceneFollowUpKind == .repair)
            #expect(setup.session.canFollowUpScene)
            #expect(setup.session.sceneCallsUsed == 1)
            #expect(setup.proposal.batch.callsUsed == 1)
            #expect(!setup.proposal.batch.isClosed)
            #expect(fixture.sceneCallCount() == 1)
            let draftOperation = try #require(log.operations.first)
            #expect(proposalPayload(setup.proposal, draftOperation.id) == Data(version2.utf8))

            let repairFollowUp = setup.session.followUpScene(setup.proposal, in: setup.document, client: client,
                                                             activity: ProviderActivity(),
                                                             authorize: { $0 == fixture.route ? fixture.authorization : nil })
            let repairTask = try #require(repairFollowUp)
            await repairTask.value
            #expect(setup.session.sceneStatus == .ready)
            #expect(setup.session.sceneCandidate?.scene == clean)
            #expect(setup.session.sceneCallsUsed == 2)
            #expect(fixture.sceneCallCount() == 2)
            #expect(log.operations.map(\.purpose) == [.sceneDraft, .sceneRepair])
            let repairOperation = log.operations[1]
            #expect(repairOperation.followUpBinding == SceneFollowUpBinding(
                priorOperationID: draftOperation.id,
                priorReplyDigest: Asset.sha256(of: Data(version2.utf8)),
                draftOperationID: setup.proposal.batch.descriptor.draftOperation.id))
            let encodedPrevious = String(decoding: try JSONEncoder().encode(version2), as: UTF8.self)
            #expect(repairOperation.prompt.contains(encodedPrevious))
            #expect(repairOperation.prompt.contains("unsupportedVersion"))
            #expect(repairOperation.prompt.contains("unapproved extra project text") == false)
        }
    }

    @Test func transcriptLevelRejectedReplyStaysClosed() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let clean = Review4SceneFixture.json(Review4SceneFixture.cleanScene())
            let fenced = "```json\n\(clean)\n```"
            let fixture = try await OfflineSceneCLI.make(draft: fenced)
            defer { fixture.clean() }
            let setup = try review4Setup(fixture)
            let log = Review4OperationLog()
            let client = fixture.client(log)
            let draftTask = setup.session.confirmScene(setup.proposal, in: setup.document, client: client,
                                                       activity: ProviderActivity(),
                                                       authorize: { $0 == fixture.route ? fixture.authorization : nil })
            let draft = try #require(draftTask)
            await draft.value
            if case .failure(.invalidOutput) = setup.session.sceneStatus {} else {
                Issue.record("Expected transcript refusal, got \(setup.session.sceneStatus)")
            }
            #expect(setup.session.sceneFollowUpKind == nil)
            #expect(!setup.session.canFollowUpScene)
            #expect(setup.proposal.batch.isClosed)
            #expect(setup.proposal.batch.callsUsed == 1)
            let operation = try #require(log.operations.first)
            #expect(proposalPayload(setup.proposal, operation.id) == nil)
            #expect(setup.session.followUpScene(setup.proposal, in: setup.document, client: client,
                                                activity: ProviderActivity(),
                                                authorize: { $0 == fixture.route ? fixture.authorization : nil }) == nil)
            #expect(fixture.sceneCallCount() == 1)
            #expect(setup.session.sceneCallsUsed == 1)
        }
    }

    /// Finding 8: session quota reads the spawn count, so busy or denied attempts stay zero and a real spawn is one.
    @Test func sceneCallsUsedFollowsSpawnedBatchCount() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let clean = Review4SceneFixture.json(Review4SceneFixture.cleanScene())
            let fixture = try await OfflineSceneCLI.make(draft: clean)
            defer { fixture.clean() }
            let client = fixture.client()

            let busySetup = try review4Setup(fixture)
            let stateFile = fixture.root.appending(path: "ProviderAdmission/state")
            let fd = open(stateFile.path, O_RDWR)
            #expect(fd >= 0)
            defer { if fd >= 0 { close(fd) } }
            #expect(flock(fd, LOCK_EX | LOCK_NB) == 0)
            let busyCall = busySetup.session.confirmScene(busySetup.proposal, in: busySetup.document, client: client,
                                                          activity: ProviderActivity(),
                                                          authorize: { $0 == fixture.route ? fixture.authorization : nil })
            let busyTask = try #require(busyCall)
            await busyTask.value
            #expect(busySetup.session.sceneStatus == .failure(.busy))
            #expect(busySetup.session.sceneCallsUsed == 0)
            #expect(busySetup.proposal.batch.callsUsed == 0)
            #expect(fixture.sceneCallCount() == 0)
            flock(fd, LOCK_UN)

            let deniedSetup = try review4Setup(fixture)
            let denied = deniedSetup.session.confirmScene(deniedSetup.proposal, in: deniedSetup.document, client: client,
                                                           activity: ProviderActivity(), authorize: { _ in nil })
            #expect(denied == nil)
            #expect(deniedSetup.session.sceneStatus == .failure(.notCleared))
            #expect(deniedSetup.session.sceneCallsUsed == 0)
            #expect(deniedSetup.proposal.batch.callsUsed == 0)
            #expect(fixture.sceneCallCount() == 0)

            let liveSetup = try review4Setup(fixture)
            let liveCall = liveSetup.session.confirmScene(liveSetup.proposal, in: liveSetup.document, client: client,
                                                          activity: ProviderActivity(),
                                                          authorize: { $0 == fixture.route ? fixture.authorization : nil })
            let liveTask = try #require(liveCall)
            await liveTask.value
            #expect(liveSetup.session.sceneStatus == .ready)
            #expect(liveSetup.session.sceneCallsUsed == 1)
            #expect(liveSetup.proposal.batch.callsUsed == 1)
            #expect(fixture.sceneCallCount() == 1)
        }
    }
}

private func proposalPayload(_ proposal: ReviewSession.SceneProposal, _ operationID: UUID) -> Data? {
    proposal.batch.settledReply(for: operationID)?.payload
}
