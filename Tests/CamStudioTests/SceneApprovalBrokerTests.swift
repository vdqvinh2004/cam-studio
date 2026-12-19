import CamKit
import Darwin
import Foundation
import os
import StudioCore
import StudioProject
import Testing
@testable import CamStudio

// MARK: - Fixture and scripted transport

@MainActor private enum BrokerFixture {
    static func scene() -> SceneV1 {
        SceneV1(style: .review, palette: ["#101010", "#F0F0F0"],
                background: .init(top: "#101010", bottom: "#101010"),
                nodes: [
                    .init(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#101010"),
                    .init(id: "title", kind: .text, x: 0.5, y: 0.2, slot: .productName,
                          size: 0.08, color: "#FFFFFF", align: .center, weight: .bold),
                ])
    }
}

@MainActor private struct BrokerTestFixture {
    let root: URL
    let url: URL
    let saved: ProjectPackage
    let document: StudioDocument
    let episode: Episode
    let shot: Shot
    let secondEpisodeID: UUID?

    static func make(twoEpisodes: Bool = false, unscopedPhoto: Asset? = nil, photoBytes: Data? = nil) async throws -> Self {
        let root = URL(filePath: "/private/tmp", directoryHint: .isDirectory).appending(path: "BrokerTests-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let url = root.appending(path: "Fixture.camstudio")
        let base = try exportFixturePackage()
        let firstEpisode = try #require(base.episodes.values.first)
        var package = base
        if let unscopedPhoto, let photoBytes {
            let graph = base.graph
            var media = base.media
            media[unscopedPhoto.digest] = photoBytes
            package = ProjectPackage(graph: .init(project: graph.project, revisions: graph.revisions,
                                                   episodes: graph.episodes, canonRevisionIDs: graph.canonRevisionIDs,
                                                   assets: graph.assets + [unscopedPhoto]), media: media,
                                     episodes: base.episodes, canon: base.canon)
        }
        var secondEpisodeID: UUID?
        if twoEpisodes {
            let second = Episode(id: UUID(), brief: firstEpisode.brief, canonRevisionID: firstEpisode.canonRevisionID,
                                 shots: firstEpisode.shots.map { Shot(id: UUID(), range: $0.range, visual: $0.visual) },
                                 editions: firstEpisode.editions)
            package = try packageWithEpisode(second, extending: package)
            secondEpisodeID = second.id
        }
        let saved = try ProjectPackageIO.save(package, to: url, expecting: nil)
        let token = saved.graph.project.saveToken
        let document = StudioDocument(package: saved, documentURL: url)
        try await document.apply(snapshot: .init(package: saved, publicationToken: token,
                                                openedToken: token, documentURL: url), previous: nil)
        let episode = try #require(saved.episodes.values.first(where: { $0.id == firstEpisode.id }))
        if twoEpisodes, document.activeEpisode?.id != episode.id {
            document.selectEpisode(episode.id)
        }
        let shot = try #require(episode.shots.first)
        return Self(root: root, url: url, saved: saved, document: document, episode: episode,
                    shot: shot, secondEpisodeID: secondEpisodeID)
    }

    func request(scene: SceneV1 = BrokerFixture.scene()) throws -> SceneApprovalRequestMessage {
        let bytes = scene.canonicalBytes
        let physical = try #require(realpath(url.path, nil))
        defer { free(physical) }
        return SceneApprovalRequestMessage(
            requestID: UUID(), packagePath: String(cString: physical), projectID: saved.graph.project.id,
            episodeID: episode.id, shotID: shot.id, baseRevisionID: saved.graph.project.headRevisionID,
            saveToken: saved.graph.project.saveToken, sceneDigest: Asset.sha256(of: bytes),
            sceneBase64: bytes.base64EncodedString())
    }

    func clean() { try? FileManager.default.removeItem(at: root) }
}

@MainActor private final class BrokerDocuments {
    var list: [SceneApprovalOpenDocument]
    init(_ fixture: BrokerTestFixture) {
        list = [SceneApprovalOpenDocument(url: fixture.url, document: fixture.document)]
    }
}

@MainActor private final class BrokerRecorder {
    var reviews: [SceneApprovalReviewContext] = []
    var applications: [SceneApprovalApplication] = []
}

private enum TransportTestError: Error {
    case disconnected
    case timedOut
    case waiterBusy
}

/// In-memory connection double: handshake peer, scripted client messages, observed server messages.
private final class ScriptedBrokerTransport: @unchecked Sendable, SceneApprovalTransport {
    private struct ReceiveWaiter {
        let id: UUID
        let continuation: CheckedContinuation<SceneApprovalClientMessage?, any Error>
    }

    private struct SentWaiter {
        let id: UUID
        let continuation: CheckedContinuation<SceneApprovalServerMessage, any Error>
    }

    private struct State {
        var peer: SceneApprovalPeerIdentity
        var connected = true
        var incoming: [SceneApprovalClientMessage] = []
        var sent: [SceneApprovalServerMessage] = []
        var sentCursor = 0
        var receiveWaiter: ReceiveWaiter?
        var sentWaiter: SentWaiter?
        var failNextSend = false
        var disconnectAfterDeliveringNext = false
    }

    private let state: OSAllocatedUnfairLock<State>

    init(peer: SceneApprovalPeerIdentity = .init(userID: getuid(), isValid: true)) {
        state = OSAllocatedUnfairLock(initialState: State(peer: peer))
    }

    func handshake() async throws -> SceneApprovalPeerIdentity {
        state.withLock { $0.peer }
    }

    func receive() async throws -> SceneApprovalClientMessage? {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                state.withLock { state in
                    if !state.incoming.isEmpty {
                        let message = state.incoming.removeFirst()
                        if state.disconnectAfterDeliveringNext {
                            state.disconnectAfterDeliveringNext = false
                            state.connected = false
                        }
                        continuation.resume(returning: message)
                    } else if !state.connected {
                        continuation.resume(returning: nil)
                    } else {
                        state.receiveWaiter = ReceiveWaiter(id: id, continuation: continuation)
                    }
                }
            }
        } onCancel: {
            state.withLock { state in
                guard let waiter = state.receiveWaiter, waiter.id == id else { return }
                state.receiveWaiter = nil
                waiter.continuation.resume(throwing: CancellationError())
            }
        }
    }

    func send(_ message: SceneApprovalServerMessage) async throws {
        let failed = state.withLock { state -> Bool in
            if state.failNextSend {
                state.failNextSend = false
                state.connected = false
                return true
            }
            state.sent.append(message)
            if let waiter = state.sentWaiter {
                state.sentWaiter = nil
                state.sentCursor = state.sent.count
                waiter.continuation.resume(returning: message)
            }
            return false
        }
        if failed { throw TransportTestError.disconnected }
    }

    func isConnected() async -> Bool {
        state.withLock { $0.connected }
    }

    func close() async {
        state.withLock { state in
            state.connected = false
            if let waiter = state.receiveWaiter {
                state.receiveWaiter = nil
                waiter.continuation.resume(returning: nil)
            }
        }
    }

    func clientSend(_ message: SceneApprovalClientMessage) {
        state.withLock { state in
            if state.disconnectAfterDeliveringNext {
                state.disconnectAfterDeliveringNext = false
                state.connected = false
            }
            if let waiter = state.receiveWaiter {
                state.receiveWaiter = nil
                waiter.continuation.resume(returning: message)
            } else {
                state.incoming.append(message)
            }
        }
    }

    /// The next send by the broker fails, simulating a lost reply after the client sent its redemption.
    func failNextBrokerSend() {
        state.withLock { $0.failNextSend = true }
    }

    /// The connection drops as soon as the next client message is delivered to the broker.
    func disconnectAfterDeliveringNextMessage() {
        state.withLock { $0.disconnectAfterDeliveringNext = true }
    }

    func disconnect() {
        state.withLock { state in
            state.connected = false
            if let waiter = state.receiveWaiter {
                state.receiveWaiter = nil
                waiter.continuation.resume(returning: nil)
            }
        }
    }

    func nextSent(timeout: Duration = .seconds(60)) async throws -> SceneApprovalServerMessage {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let outcome = state.withLock { state -> (SceneApprovalServerMessage?, Bool, Bool) in
                    if state.sentCursor < state.sent.count {
                        let message = state.sent[state.sentCursor]
                        state.sentCursor += 1
                        return (message, false, false)
                    }
                    if state.sentWaiter != nil { return (nil, true, false) }
                    state.sentWaiter = SentWaiter(id: id, continuation: continuation)
                    return (nil, false, true)
                }
                if let immediate = outcome.0 {
                    continuation.resume(returning: immediate)
                    return
                }
                if outcome.1 {
                    continuation.resume(throwing: TransportTestError.waiterBusy)
                    return
                }
                Task {
                    try? await Task.sleep(for: timeout)
                    Self.expireSentWaiter(id, state: state)
                }
            }
        } onCancel: {
            Self.expireSentWaiter(id, state: state)
        }
    }

    func allSent() -> [SceneApprovalServerMessage] {
        state.withLock { $0.sent }
    }

    private static func expireSentWaiter(_ id: UUID, state: OSAllocatedUnfairLock<ScriptedBrokerTransport.State>) {
        state.withLock { state in
            guard let waiter = state.sentWaiter, waiter.id == id else { return }
            state.sentWaiter = nil
            waiter.continuation.resume(throwing: TransportTestError.timedOut)
        }
    }
}

@MainActor private func nextServerMessage(_ transport: ScriptedBrokerTransport,
                                         timeout: Duration = .seconds(60)) async throws -> SceneApprovalServerMessage {
    try await transport.nextSent(timeout: timeout)
}

@MainActor private func nextResult(_ transport: ScriptedBrokerTransport,
                                   timeout: Duration = .seconds(60)) async throws -> SceneApprovalResultMessage {
    let message = try await nextServerMessage(transport, timeout: timeout)
    guard case let .result(result) = message else {
        Issue.record("Expected a terminal result, got \(message)")
        throw TransportTestError.timedOut
    }
    return result
}

@MainActor private func nextGrant(_ transport: ScriptedBrokerTransport,
                                  timeout: Duration = .seconds(60)) async throws -> SceneApprovalGrantMessage {
    let message = try await nextServerMessage(transport, timeout: timeout)
    guard case let .grant(grant) = message else {
        Issue.record("Expected a grant, got \(message)")
        throw TransportTestError.timedOut
    }
    return grant
}

private func isGrant(_ message: SceneApprovalServerMessage) -> Bool {
    if case .grant = message { return true }
    return false
}

// MARK: - Tests

@Suite(.serialized) @MainActor struct SceneApprovalBrokerTests {
    @Test func refusesSavedPhotoOutsideTheBoundEpisodeAndCanon() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"))
            let photo = Asset(digest: Asset.sha256(of: png), kind: .photo, format: .png,
                              provenance: .init(origin: .userImport, source: "Unscoped fixture", rights: "Fixture"),
                              exportUse: .cleared)
            let fixture = try await BrokerTestFixture.make(unscopedPhoto: photo, photoBytes: png)
            defer { fixture.clean() }
            let scene = SceneV1(style: .review, nodes: [
                .init(id: "other", kind: .image, x: 0.25, y: 0.25, w: 0.5, h: 0.5,
                      assetDigest: photo.digest, fit: .contain),
            ])
            let documents = BrokerDocuments(fixture)
            let broker = SceneApprovalBroker(documents: { documents.list }, reviewer: { _ in .decline },
                                             apply: { _ in .failure(.internalFailure) }, activity: StudioActivity())
            let request = try fixture.request(scene: SceneV1.decode(scene.canonicalBytes))
            let transport = ScriptedBrokerTransport()
            let server = Task { await broker.serve(transport) }
            transport.clientSend(.request(request))
            let result = try await nextResult(transport)
            await server.value
            #expect(result.result == .failure(.invalidScene))
        }
    }

    @Test func localConnectionReceivesTerminalDenialThroughTheSharedProtocol() async throws {
        let fixture = try await BrokerTestFixture.make()
        defer { fixture.clean() }
        let parent = URL(filePath: "/private/tmp").appending(path: "cs-broker-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: parent) }
        let endpoint = SceneApprovalEndpoint(directory: parent.appending(path: "broker"))
        let listener = try SceneApprovalListener(endpoint: endpoint)
        let documents = BrokerDocuments(fixture)
        let broker = SceneApprovalBroker(documents: { documents.list }, reviewer: { _ in .decline },
                                         apply: { _ in .failure(.internalFailure) }, activity: StudioActivity())
        let server = Task { await StyleRelease.$override.withValue([.review: true]) { await broker.serve(listener) } }
        defer { server.cancel() }
        let until = ContinuousClock.now + .seconds(5)
        let client = try await endpoint.connect(until: until)
        let request = try fixture.request()
        try await client.send(SceneApprovalProtocol.encode(.request(request)), until: until)
        let frame = try #require(try await client.receive(until: until))
        let message = try SceneApprovalProtocol.decodeServer(frame)
        #expect(message == .result(.init(requestID: request.requestID, result: .failure(.confirmationDenied))))
        #expect(try await client.receive(until: until) == nil)
        await client.close()
        server.cancel()
        await server.value
    }

    @Test func declineDeniesWithoutGrantOrApply() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let fixture = try await BrokerTestFixture.make()
            defer { fixture.clean() }
            let documents = BrokerDocuments(fixture)
            let recorder = BrokerRecorder()
            let transport = ScriptedBrokerTransport()
            let broker = SceneApprovalBroker(
                documents: { documents.list },
                reviewer: { context in
                    recorder.reviews.append(context)
                    return .decline
                },
                apply: { application in
                    recorder.applications.append(application)
                    return .success(.init(outcome: "applied", revisionID: UUID(), renderAssetDigest: nil))
                },
                activity: StudioActivity(), timing: .init(review: .seconds(60), redeem: .seconds(60), apply: .seconds(60)))
            let server = Task { await broker.serve(transport) }
            let request = try fixture.request()
            transport.clientSend(.request(request))

            let result = try await nextResult(transport)
            await server.value
            #expect(result.requestID == request.requestID)
            #expect(result.result == .failure(.confirmationDenied))
            #expect(recorder.reviews.count == 1)
            #expect(recorder.reviews.first?.isNoChange == false)
            #expect(recorder.applications.isEmpty)
            #expect(!transport.allSent().contains(where: isGrant))
        }
    }

    @Test func explicitApprovalIssuesOneUseGrantAndAppliesOnceOnRedeem() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let fixture = try await BrokerTestFixture.make()
            defer { fixture.clean() }
            let documents = BrokerDocuments(fixture)
            let recorder = BrokerRecorder()
            let transport = ScriptedBrokerTransport()
            let revisionID = UUID()
            let renderDigest = Asset.sha256(of: Data("synthetic render".utf8))
            let broker = SceneApprovalBroker(
                documents: { documents.list },
                reviewer: { context in
                    recorder.reviews.append(context)
                    return .approveOnce
                },
                apply: { application in
                    recorder.applications.append(application)
                    return .success(.init(outcome: "applied", revisionID: revisionID, renderAssetDigest: renderDigest))
                },
                activity: StudioActivity(), timing: .init(review: .seconds(60), redeem: .seconds(60), apply: .seconds(60)))
            let server = Task { await broker.serve(transport) }
            let request = try fixture.request()
            transport.clientSend(.request(request))

            let grant = try await nextGrant(transport)
            #expect(grant.protocolVersion == "camstudio.accept.v1")
            #expect(grant.requestID == request.requestID)
            #expect(grant.token.count == 43)
            #expect(!grant.token.contains("="))
            #expect(grant.token.unicodeScalars.allSatisfy { scalar in
                (48...57).contains(scalar.value) || (65...90).contains(scalar.value)
                    || (97...122).contains(scalar.value) || scalar == "-" || scalar == "_"
            })
            #expect(recorder.reviews.count == 1)
            #expect(recorder.reviews.first?.target.projectID == request.projectID)
            #expect(recorder.reviews.first?.target.episodeID == request.episodeID)
            #expect(recorder.reviews.first?.target.shotID == request.shotID)
            #expect(recorder.reviews.first?.target.baseRevisionID == request.baseRevisionID)
            #expect(recorder.reviews.first?.target.saveToken == request.saveToken)
            #expect(recorder.reviews.first?.candidate.sceneDigest == request.sceneDigest)
            #expect(recorder.reviews.first?.candidate.validation.isPass == true)
            #expect(recorder.applications.isEmpty)

            transport.clientSend(.redeem(.init(requestID: request.requestID, token: grant.token)))
            let result = try await nextResult(transport)
            await server.value
            #expect(result.requestID == request.requestID)
            #expect(result.result == .success(.init(outcome: "applied", revisionID: revisionID,
                                                    renderAssetDigest: renderDigest)))
            #expect(recorder.applications.count == 1)
            #expect(recorder.applications.first?.target == recorder.reviews.first?.target)
            #expect(recorder.applications.first?.documentIdentity == ObjectIdentifier(fixture.document))
            #expect(recorder.applications.first?.expectedEditEpoch == fixture.document.editEpoch)
            #expect(recorder.applications.first?.candidate.sceneDigest == request.sceneDigest)
            #expect(recorder.applications.first?.requestID == request.requestID)
        }
    }

    @Test func reviewAndRedemptionExpiryRefuseWithoutApply() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            // Review expires before approval: no grant is issued.
            do {
                let fixture = try await BrokerTestFixture.make()
                defer { fixture.clean() }
                let documents = BrokerDocuments(fixture)
                let recorder = BrokerRecorder()
                let transport = ScriptedBrokerTransport()
                let broker = SceneApprovalBroker(
                    documents: { documents.list },
                    reviewer: { _ in
                        try? await Task.sleep(for: .seconds(5))
                        return .approveOnce
                    },
                    apply: { application in
                        recorder.applications.append(application)
                        return .success(.init(outcome: "applied", revisionID: UUID(), renderAssetDigest: nil))
                    },
                    activity: StudioActivity(),
                    timing: .init(review: .milliseconds(100), redeem: .seconds(60), apply: .seconds(60)))
                let server = Task { await broker.serve(transport) }
                transport.clientSend(.request(try fixture.request()))
                let result = try await nextResult(transport)
                await server.value
                #expect(result.result == .failure(.confirmationExpired))
                #expect(recorder.applications.isEmpty)
                #expect(!transport.allSent().contains(where: isGrant))
            }

            // Grant expires before redemption: issuing the token did not authorize an apply.
            do {
                let fixture = try await BrokerTestFixture.make()
                defer { fixture.clean() }
                let documents = BrokerDocuments(fixture)
                let recorder = BrokerRecorder()
                let transport = ScriptedBrokerTransport()
                let broker = SceneApprovalBroker(
                    documents: { documents.list },
                    reviewer: { _ in .approveOnce },
                    apply: { application in
                        recorder.applications.append(application)
                        return .success(.init(outcome: "applied", revisionID: UUID(), renderAssetDigest: nil))
                    },
                    activity: StudioActivity(),
                    timing: .init(review: .seconds(60), redeem: .milliseconds(100), apply: .seconds(60)))
                let server = Task { await broker.serve(transport) }
                let request = try fixture.request()
                transport.clientSend(.request(request))
                let grant = try await nextGrant(transport)
                #expect(grant.requestID == request.requestID)
                let result = try await nextResult(transport)
                await server.value
                #expect(result.result == .failure(.confirmationExpired))
                #expect(recorder.applications.isEmpty)
            }
        }
    }

    @Test func alteredOrReplayedRedemptionIsRefused() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            // Altered token on a live grant is invalid and never applies.
            do {
                let fixture = try await BrokerTestFixture.make()
                defer { fixture.clean() }
                let documents = BrokerDocuments(fixture)
                let recorder = BrokerRecorder()
                let transport = ScriptedBrokerTransport()
                let broker = SceneApprovalBroker(
                    documents: { documents.list },
                    reviewer: { _ in .approveOnce },
                    apply: { application in
                        recorder.applications.append(application)
                        return .success(.init(outcome: "applied", revisionID: UUID(), renderAssetDigest: nil))
                    },
                    activity: StudioActivity(), timing: .init(review: .seconds(60), redeem: .seconds(60), apply: .seconds(60)))
                let server = Task { await broker.serve(transport) }
                let request = try fixture.request()
                transport.clientSend(.request(request))
                let grant = try await nextGrant(transport)
                let altered = String(grant.token.dropLast()) + (grant.token.hasSuffix("A") ? "B" : "A")
                transport.clientSend(.redeem(.init(requestID: request.requestID, token: altered)))
                let result = try await nextResult(transport)
                await server.value
                #expect(result.result == .failure(.confirmationInvalid))
                #expect(recorder.applications.isEmpty)
            }

            // Replaying the consumed token on another connection is invalid and cannot apply again.
            do {
                let fixture = try await BrokerTestFixture.make()
                defer { fixture.clean() }
                let documents = BrokerDocuments(fixture)
                let recorder = BrokerRecorder()
                let broker = SceneApprovalBroker(
                    documents: { documents.list },
                    reviewer: { _ in .approveOnce },
                    apply: { application in
                        recorder.applications.append(application)
                        return .success(.init(outcome: "applied", revisionID: UUID(), renderAssetDigest: nil))
                    },
                    activity: StudioActivity(), timing: .init(review: .seconds(60), redeem: .seconds(60), apply: .seconds(60)))
                let first = ScriptedBrokerTransport()
                let server = Task { await broker.serve(first) }
                let request = try fixture.request()
                first.clientSend(.request(request))
                let grant = try await nextGrant(first)
                first.clientSend(.redeem(.init(requestID: request.requestID, token: grant.token)))
                let firstResult = try await nextResult(first)
                await server.value
                #expect(firstResult.result != .failure(.confirmationInvalid))
                #expect(recorder.applications.count == 1)

                let replay = ScriptedBrokerTransport()
                let replayServer = Task { await broker.serve(replay) }
                replay.clientSend(.redeem(.init(requestID: request.requestID, token: grant.token)))
                let replayResult = try await nextResult(replay)
                await replayServer.value
                #expect(replayResult.result == .failure(.confirmationInvalid))
                #expect(recorder.applications.count == 1)
            }
        }
    }

    @Test func substitutionOfRequestBindingIsRefusedBeforeReview() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let fixture = try await BrokerTestFixture.make()
            defer { fixture.clean() }
            let documents = BrokerDocuments(fixture)
            let recorder = BrokerRecorder()
            let broker = SceneApprovalBroker(
                documents: { documents.list },
                reviewer: { context in
                    recorder.reviews.append(context)
                    return .decline
                },
                apply: { application in
                    recorder.applications.append(application)
                    return .success(.init(outcome: "applied", revisionID: UUID(), renderAssetDigest: nil))
                },
                activity: StudioActivity(), timing: .init(review: .seconds(60), redeem: .seconds(60), apply: .seconds(60)))
            let base = try fixture.request()
            var wrongDigest = base
            wrongDigest.sceneDigest = String(repeating: "0", count: 64)
            var wrongBase64 = base
            wrongBase64.sceneBase64 = "not-base64"
            var wrongProject = base
            wrongProject.projectID = UUID()
            var wrongShot = base
            wrongShot.shotID = UUID()
            for (label, request) in [("digest", wrongDigest), ("base64", wrongBase64),
                                     ("project", wrongProject), ("shot", wrongShot)] {
                let transport = ScriptedBrokerTransport()
                let server = Task { await broker.serve(transport) }
                transport.clientSend(.request(request))
                let result = try await nextResult(transport)
                await server.value
                #expect(result.result == .failure(.confirmationInvalid), "\(label)")
            }
            #expect(recorder.reviews.isEmpty)
            #expect(recorder.applications.isEmpty)
        }
    }

    @Test func documentSwitchingCloseAndDirtyStateAreRefused() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            // Switching the active episode after the grant refuses redemption without applying.
            do {
                let fixture = try await BrokerTestFixture.make(twoEpisodes: true)
                defer { fixture.clean() }
                let secondID = try #require(fixture.secondEpisodeID)
                let documents = BrokerDocuments(fixture)
                let recorder = BrokerRecorder()
                let transport = ScriptedBrokerTransport()
                let broker = SceneApprovalBroker(
                    documents: { documents.list },
                    reviewer: { _ in .approveOnce },
                    apply: { application in
                        recorder.applications.append(application)
                        return .success(.init(outcome: "applied", revisionID: UUID(), renderAssetDigest: nil))
                    },
                    activity: StudioActivity(), timing: .init(review: .seconds(60), redeem: .seconds(60), apply: .seconds(60)))
                let server = Task { await broker.serve(transport) }
                let request = try fixture.request()
                transport.clientSend(.request(request))
                let grant = try await nextGrant(transport)
                fixture.document.selectEpisode(secondID)
                transport.clientSend(.redeem(.init(requestID: request.requestID, token: grant.token)))
                let result = try await nextResult(transport)
                await server.value
                #expect(result.result == .failure(.documentBlocked))
                #expect(recorder.applications.isEmpty)
            }

            // Closing the matching document before the request refuses with documentNotOpen.
            do {
                let fixture = try await BrokerTestFixture.make()
                defer { fixture.clean() }
                let documents = BrokerDocuments(fixture)
                let recorder = BrokerRecorder()
                let transport = ScriptedBrokerTransport()
                let broker = SceneApprovalBroker(
                    documents: { documents.list },
                    reviewer: { _ in .approveOnce },
                    apply: { application in
                        recorder.applications.append(application)
                        return .success(.init(outcome: "applied", revisionID: UUID(), renderAssetDigest: nil))
                    },
                    activity: StudioActivity(), timing: .init(review: .seconds(60), redeem: .seconds(60), apply: .seconds(60)))
                documents.list.removeAll()
                let server = Task { await broker.serve(transport) }
                transport.clientSend(.request(try fixture.request()))
                let result = try await nextResult(transport)
                await server.value
                #expect(result.result == .failure(.documentNotOpen))
                #expect(recorder.applications.isEmpty)
            }

            // Closing after the grant refuses redemption without applying.
            do {
                let fixture = try await BrokerTestFixture.make()
                defer { fixture.clean() }
                let documents = BrokerDocuments(fixture)
                let recorder = BrokerRecorder()
                let transport = ScriptedBrokerTransport()
                let broker = SceneApprovalBroker(
                    documents: { documents.list },
                    reviewer: { _ in .approveOnce },
                    apply: { application in
                        recorder.applications.append(application)
                        return .success(.init(outcome: "applied", revisionID: UUID(), renderAssetDigest: nil))
                    },
                    activity: StudioActivity(), timing: .init(review: .seconds(60), redeem: .seconds(60), apply: .seconds(60)))
                let server = Task { await broker.serve(transport) }
                let request = try fixture.request()
                transport.clientSend(.request(request))
                let grant = try await nextGrant(transport)
                documents.list.removeAll()
                transport.clientSend(.redeem(.init(requestID: request.requestID, token: grant.token)))
                let result = try await nextResult(transport)
                await server.value
                #expect(result.result == .failure(.documentNotOpen))
                #expect(recorder.applications.isEmpty)
            }

            // Unsaved local edits make the document dirty and refuse the request.
            do {
                let fixture = try await BrokerTestFixture.make()
                defer { fixture.clean() }
                let documents = BrokerDocuments(fixture)
                let recorder = BrokerRecorder()
                let transport = ScriptedBrokerTransport()
                let broker = SceneApprovalBroker(
                    documents: { documents.list },
                    reviewer: { _ in .approveOnce },
                    apply: { application in
                        recorder.applications.append(application)
                        return .success(.init(outcome: "applied", revisionID: UUID(), renderAssetDigest: nil))
                    },
                    activity: StudioActivity(), timing: .init(review: .seconds(60), redeem: .seconds(60), apply: .seconds(60)))
                try fixture.document.accept(appendingRevision(to: fixture.saved), undoManager: UndoManager())
                let server = Task { await broker.serve(transport) }
                transport.clientSend(.request(try fixture.request()))
                let result = try await nextResult(transport)
                await server.value
                #expect(result.result == .failure(.documentBlocked))
                #expect(recorder.applications.isEmpty)
            }
        }
    }

    @Test func undoToSavedHeadStillBlocksUntilTheHistoryIsSaved() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let fixture = try await BrokerTestFixture.make()
            defer { fixture.clean() }
            let documents = BrokerDocuments(fixture)
            let undo = UndoManager()
            undo.groupsByEvent = false
            undo.beginUndoGrouping()
            try fixture.document.accept(appendingRevision(to: fixture.saved), undoManager: undo)
            undo.endUndoGrouping()
            undo.undo()
            #expect(fixture.document.head?.id == fixture.saved.graph.project.headRevisionID)
            #expect(fixture.document.package.graph.revisions.count == fixture.saved.graph.revisions.count + 1)

            let recorder = BrokerRecorder()
            let broker = SceneApprovalBroker(documents: { documents.list }, reviewer: { context in
                recorder.reviews.append(context)
                return .decline
            }, apply: { _ in .failure(.internalFailure) }, activity: StudioActivity())
            func requestReview(_ request: SceneApprovalRequestMessage) async throws -> SceneApprovalBrokerResult {
                let transport = ScriptedBrokerTransport()
                let server = Task { await broker.serve(transport) }
                transport.clientSend(.request(request))
                let result = try await nextResult(transport)
                await server.value
                return result.result
            }
            var request = try fixture.request()
            #expect(try await requestReview(request) == .failure(.documentBlocked))
            #expect(recorder.reviews.isEmpty)

            let snapshot = try await fixture.document.snapshot(contentType: CamStudioApp.projectType)
            request.saveToken = snapshot.publicationToken
            let progress = ProgressManager(totalCount: 1)
            try await StudioDocument.Writer().write(snapshot: snapshot, to: fixture.url, previous: nil,
                                                    progress: progress.subprogress(assigningCount: 1))
            #expect(try await requestReview(request) == .failure(.confirmationDenied))
            #expect(recorder.reviews.count == 1)
        }
    }

    @Test func staleBaseAndBusyStatesAreRejected() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            @MainActor func runRejected(_ request: SceneApprovalRequestMessage, transport: ScriptedBrokerTransport,
                                        broker: SceneApprovalBroker) async throws -> SceneApprovalResultMessage {
                let server = Task { await broker.serve(transport) }
                transport.clientSend(.request(request))
                let result = try await nextResult(transport)
                await server.value
                return result
            }

            // Wrong base revision or save witness is stale.
            do {
                let fixture = try await BrokerTestFixture.make()
                defer { fixture.clean() }
                let documents = BrokerDocuments(fixture)
                let recorder = BrokerRecorder()
                let broker = SceneApprovalBroker(
                    documents: { documents.list },
                    reviewer: { _ in .approveOnce },
                    apply: { application in
                        recorder.applications.append(application)
                        return .success(.init(outcome: "applied", revisionID: UUID(), renderAssetDigest: nil))
                    },
                    activity: StudioActivity(), timing: .init(review: .seconds(60), redeem: .seconds(60), apply: .seconds(60)))
                var wrongBase = try fixture.request()
                wrongBase.baseRevisionID = UUID()
                let baseTransport = ScriptedBrokerTransport()
                let baseResult = try await runRejected(wrongBase, transport: baseTransport, broker: broker)
                #expect(baseResult.result == .failure(.staleBase))
                var wrongToken = try fixture.request()
                wrongToken.saveToken = UUID()
                let tokenTransport = ScriptedBrokerTransport()
                let tokenResult = try await runRejected(wrongToken, transport: tokenTransport, broker: broker)
                #expect(tokenResult.result == .failure(.staleBase))
                #expect(recorder.reviews.isEmpty)
                #expect(recorder.applications.isEmpty)
            }

            // An external save changes the disk witness on the open document.
            do {
                let fixture = try await BrokerTestFixture.make()
                defer { fixture.clean() }
                let documents = BrokerDocuments(fixture)
                let recorder = BrokerRecorder()
                let broker = SceneApprovalBroker(
                    documents: { documents.list },
                    reviewer: { _ in .approveOnce },
                    apply: { application in
                        recorder.applications.append(application)
                        return .success(.init(outcome: "applied", revisionID: UUID(), renderAssetDigest: nil))
                    },
                    activity: StudioActivity(), timing: .init(review: .seconds(60), redeem: .seconds(60), apply: .seconds(60)))
                _ = try ProjectPackageIO.save(appendingRevision(to: fixture.saved), to: fixture.url,
                                              expecting: fixture.saved.graph.project.saveToken)
                let result = try await runRejected(try fixture.request(), transport: ScriptedBrokerTransport(), broker: broker)
                #expect(result.result == .failure(.staleBase))
                #expect(recorder.applications.isEmpty)
            }

            // A render lease blocks the document; the lease is checked again before apply.
            do {
                let fixture = try await BrokerTestFixture.make()
                defer { fixture.clean() }
                let documents = BrokerDocuments(fixture)
                let recorder = BrokerRecorder()
                let activity = StudioActivity()
                let lease = activity.begin(.rendering)
                let broker = SceneApprovalBroker(
                    documents: { documents.list },
                    reviewer: { _ in .approveOnce },
                    apply: { application in
                        recorder.applications.append(application)
                        return .success(.init(outcome: "applied", revisionID: UUID(), renderAssetDigest: nil))
                    },
                    activity: activity, timing: .init(review: .seconds(60), redeem: .seconds(60), apply: .seconds(60)))
                let busyTransport = ScriptedBrokerTransport()
                let busyResult = try await runRejected(try fixture.request(), transport: busyTransport, broker: broker)
                #expect(busyResult.result == .failure(.documentBlocked))
                activity.end(.rendering, lease)

                let transport = ScriptedBrokerTransport()
                let server = Task { await broker.serve(transport) }
                let request = try fixture.request()
                transport.clientSend(.request(request))
                let grant = try await nextGrant(transport)
                let savingLease = activity.begin(.saving)
                transport.clientSend(.redeem(.init(requestID: request.requestID, token: grant.token)))
                let result = try await nextResult(transport)
                await server.value
                activity.end(.saving, savingLease)
                #expect(result.result == .failure(.documentBlocked))
                #expect(recorder.applications.isEmpty)
            }
        }
    }

    @Test func peerAndProtocolVersionMismatchAreRejected() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let fixture = try await BrokerTestFixture.make()
            defer { fixture.clean() }
            let documents = BrokerDocuments(fixture)
            let recorder = BrokerRecorder()
            let broker = SceneApprovalBroker(
                documents: { documents.list },
                reviewer: { context in
                    recorder.reviews.append(context)
                    return .decline
                },
                apply: { application in
                    recorder.applications.append(application)
                    return .success(.init(outcome: "applied", revisionID: UUID(), renderAssetDigest: nil))
                },
                activity: StudioActivity(), timing: .init(review: .seconds(60), redeem: .seconds(60), apply: .seconds(60)))

            for peer in [SceneApprovalPeerIdentity(userID: getuid() &+ 1, isValid: true),
                         SceneApprovalPeerIdentity(userID: getuid(), isValid: false)] {
                let transport = ScriptedBrokerTransport(peer: peer)
                let server = Task { await broker.serve(transport) }
                transport.clientSend(.request(try fixture.request()))
                await server.value
                #expect(transport.allSent().isEmpty)
                #expect(recorder.reviews.isEmpty)
                #expect(recorder.applications.isEmpty)
            }

            for (label, mutate) in [
                ("version", { (request: inout SceneApprovalRequestMessage) in request.protocolVersion = "camstudio.accept.v2" }),
                ("operation", { (request: inout SceneApprovalRequestMessage) in request.operation = "sceneDelete" }),
            ] {
                var request = try fixture.request()
                mutate(&request)
                let transport = ScriptedBrokerTransport()
                let server = Task { await broker.serve(transport) }
                transport.clientSend(.request(request))
                let result = try await nextResult(transport)
                await server.value
                #expect(result.result == .failure(.confirmationInvalid), "\(label)")
            }
            #expect(recorder.reviews.isEmpty)
            #expect(recorder.applications.isEmpty)
        }
    }

    @Test func disconnectAndLostReplyNeverApplyAfterDisconnectAndNeverRollBackApplied() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            // Disconnect after the grant, before redemption: no apply, and the active request slot is released.
            do {
                let fixture = try await BrokerTestFixture.make()
                defer { fixture.clean() }
                let documents = BrokerDocuments(fixture)
                let recorder = BrokerRecorder()
                let broker = SceneApprovalBroker(
                    documents: { documents.list },
                    reviewer: { _ in .approveOnce },
                    apply: { application in
                        recorder.applications.append(application)
                        return .success(.init(outcome: "applied", revisionID: UUID(), renderAssetDigest: nil))
                    },
                    activity: StudioActivity(), timing: .init(review: .seconds(60), redeem: .seconds(60), apply: .seconds(60)))
                let first = ScriptedBrokerTransport()
                let firstServer = Task { await broker.serve(first) }
                let request = try fixture.request()
                first.clientSend(.request(request))
                _ = try await nextGrant(first)
                first.disconnect()
                await firstServer.value
                #expect(recorder.applications.isEmpty)

                // The freed slot accepts a later independent request.
                let next = ScriptedBrokerTransport()
                let nextServer = Task { await broker.serve(next) }
                let nextRequest = try fixture.request()
                next.clientSend(.request(nextRequest))
                let grant = try await nextGrant(next)
                next.clientSend(.redeem(.init(requestID: nextRequest.requestID, token: grant.token)))
                let result = try await nextResult(next)
                await nextServer.value
                #expect(result.result != .failure(.confirmationInvalid))
                #expect(recorder.applications.count == 1)
            }

            // Disconnect after redemption delivery but before apply: the consumed grant never applies.
            do {
                let fixture = try await BrokerTestFixture.make()
                defer { fixture.clean() }
                let documents = BrokerDocuments(fixture)
                let recorder = BrokerRecorder()
                let transport = ScriptedBrokerTransport()
                let broker = SceneApprovalBroker(
                    documents: { documents.list },
                    reviewer: { _ in .approveOnce },
                    apply: { application in
                        recorder.applications.append(application)
                        return .success(.init(outcome: "applied", revisionID: UUID(), renderAssetDigest: nil))
                    },
                    activity: StudioActivity(), timing: .init(review: .seconds(60), redeem: .seconds(60), apply: .seconds(60)))
                let server = Task { await broker.serve(transport) }
                let request = try fixture.request()
                transport.clientSend(.request(request))
                let grant = try await nextGrant(transport)
                transport.disconnectAfterDeliveringNextMessage()
                transport.clientSend(.redeem(.init(requestID: request.requestID, token: grant.token)))
                await server.value
                #expect(recorder.applications.isEmpty)
            }

            // A lost terminal reply after apply leaves the single application in place; no retry or rollback.
            do {
                let fixture = try await BrokerTestFixture.make()
                defer { fixture.clean() }
                let documents = BrokerDocuments(fixture)
                let recorder = BrokerRecorder()
                let transport = ScriptedBrokerTransport()
                let broker = SceneApprovalBroker(
                    documents: { documents.list },
                    reviewer: { _ in .approveOnce },
                    apply: { application in
                        recorder.applications.append(application)
                        return .success(.init(outcome: "applied", revisionID: UUID(), renderAssetDigest: nil))
                    },
                    activity: StudioActivity(), timing: .init(review: .seconds(60), redeem: .seconds(60), apply: .seconds(60)))
                let server = Task { await broker.serve(transport) }
                let request = try fixture.request()
                transport.clientSend(.request(request))
                let grant = try await nextGrant(transport)
                transport.failNextBrokerSend()
                transport.clientSend(.redeem(.init(requestID: request.requestID, token: grant.token)))
                await server.value
                #expect(recorder.applications.count == 1)
                #expect(transport.allSent().filter(\.isGrantMessage).count == 1)
                #expect(transport.allSent().filter(\.isResultMessage).isEmpty)
            }
        }
    }

    @Test func competingRequestsAndAmbiguousDocumentsAreBlocked() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let fixture = try await BrokerTestFixture.make()
            defer { fixture.clean() }
            let documents = BrokerDocuments(fixture)
            let recorder = BrokerRecorder()
            let broker = SceneApprovalBroker(
                documents: { documents.list },
                reviewer: { context in
                    recorder.reviews.append(context)
                    return .approveOnce
                },
                apply: { application in
                    recorder.applications.append(application)
                    return .success(.init(outcome: "applied", revisionID: UUID(), renderAssetDigest: nil))
                },
                activity: StudioActivity(), timing: .init(review: .seconds(60), redeem: .seconds(60), apply: .seconds(60)))

            let firstRequest = try fixture.request()
            let first = ScriptedBrokerTransport()
            let firstServer = Task { await broker.serve(first) }
            first.clientSend(.request(firstRequest))
            let grant = try await nextGrant(first)

            let secondRequest = try fixture.request()
            let second = ScriptedBrokerTransport()
            let secondServer = Task { await broker.serve(second) }
            second.clientSend(.request(secondRequest))
            let blocked = try await nextResult(second)
            await secondServer.value
            #expect(blocked.result == .failure(.documentBlocked))
            #expect(recorder.reviews.count == 1)
            #expect(recorder.applications.isEmpty)

            first.clientSend(.redeem(.init(requestID: firstRequest.requestID, token: grant.token)))
            let applied = try await nextResult(first)
            await firstServer.value
            #expect(applied.result != .failure(.confirmationInvalid))
            #expect(recorder.applications.count == 1)

            // Two open documents matching the same physical package path are ambiguous and fail closed.
            let ambiguous = BrokerDocuments(fixture)
            let secondDocument = StudioDocument(package: fixture.saved, documentURL: fixture.url)
            let token = fixture.saved.graph.project.saveToken
            try await secondDocument.apply(snapshot: .init(package: fixture.saved, publicationToken: token,
                                                           openedToken: token, documentURL: fixture.url), previous: nil)
            ambiguous.list.append(SceneApprovalOpenDocument(url: fixture.url, document: secondDocument))
            let ambiguousBroker = SceneApprovalBroker(
                documents: { ambiguous.list },
                reviewer: { _ in .approveOnce },
                apply: { _ in .success(.init(outcome: "applied", revisionID: UUID(), renderAssetDigest: nil)) },
                activity: StudioActivity(), timing: .init(review: .seconds(60), redeem: .seconds(60), apply: .seconds(60)))
            let ambiguousTransport = ScriptedBrokerTransport()
            let ambiguousServer = Task { await ambiguousBroker.serve(ambiguousTransport) }
            ambiguousTransport.clientSend(.request(try fixture.request()))
            let ambiguousResult = try await nextResult(ambiguousTransport)
            await ambiguousServer.value
            #expect(ambiguousResult.result == .failure(.documentBlocked))
        }
    }
}

private extension SceneApprovalServerMessage {
    var isGrantMessage: Bool {
        if case .grant = self { return true }
        return false
    }
    var isResultMessage: Bool {
        if case .result = self { return true }
        return false
    }
}
