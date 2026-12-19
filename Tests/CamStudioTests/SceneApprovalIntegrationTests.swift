import Foundation
import StudioCore
import StudioProject
import Testing
@testable import CamStudio

@Suite(.serialized) @MainActor struct SceneApprovalIntegrationTests {
    @Test func approvalAppliesOnceInTheMatchingDocumentWithoutSaving() async throws {
        try await StyleRelease.$override.withValue([.review: true]) {
            let fixture = try await Fixture.make()
            defer { fixture.clean() }
            let session = ReviewSession()
            let undo = UndoManager()
            let broker = SceneApprovalBroker(documents: {
                [.init(url: fixture.url, document: fixture.document, windowID: fixture.windowID,
                       session: session, undo: undo, review: { _ in .approveOnce })]
            }, activity: StudioActivity())
            let listener = try SceneApprovalListener(endpoint: fixture.endpoint)
            let server = Task { await broker.serve(listener) }
            defer { server.cancel() }

            let socket = try await fixture.connect()
            let request = fixture.request()
            let grant = try await Self.ask(request, on: socket)
            let result = try await Self.redeem(grant, on: socket)
            guard case let .success(outcome) = result.result else {
                Issue.record("Expected an applied result, got \(result.result)")
                return
            }
            #expect(outcome.outcome == "applied")
            #expect(outcome.revisionID == fixture.document.head?.id)
            #expect(fixture.document.head?.parentID == request.baseRevisionID)
            #expect(fixture.document.package.graph.revisions.count == fixture.saved.graph.revisions.count + 1)
            #expect(fixture.document.activeEpisode?.shots.dropFirst().elementsEqual(fixture.episode.shots.dropFirst()) == true)
            let disk = try ProjectPackageIO.manifest(at: fixture.url)
            #expect(disk.headRevisionID == request.baseRevisionID)
            #expect(disk.saveToken == request.saveToken)
            #expect(undo.canUndo)
            await socket.close()
        }
    }

    private static func ask(_ request: SceneApprovalRequestMessage, on socket: SceneApprovalSocket) async throws
        -> SceneApprovalGrantMessage {
        let until = ContinuousClock.now + .seconds(5)
        try await socket.send(SceneApprovalProtocol.encode(.request(request)), until: until)
        let frame = try #require(try await socket.receive(until: until))
        guard case let .grant(grant) = try SceneApprovalProtocol.decodeServer(frame) else {
            throw IntegrationIssue.expectedGrant
        }
        #expect(grant.requestID == request.requestID)
        return grant
    }

    private static func redeem(_ grant: SceneApprovalGrantMessage, on socket: SceneApprovalSocket) async throws
        -> SceneApprovalResultMessage {
        let until = ContinuousClock.now + .seconds(10)
        let redeem = SceneApprovalRedeemMessage(requestID: grant.requestID, token: grant.token)
        try await socket.send(SceneApprovalProtocol.encode(.redeem(redeem)), until: until)
        let frame = try #require(try await socket.receive(until: until))
        guard case let .result(result) = try SceneApprovalProtocol.decodeServer(frame) else {
            throw IntegrationIssue.expectedResult
        }
        #expect(result.requestID == grant.requestID)
        return result
    }

    private enum IntegrationIssue: Error { case expectedGrant, expectedResult }

    private struct Fixture {
        let root: URL
        let url: URL
        let saved: ProjectPackage
        let document: StudioDocument
        let episode: Episode
        let windowID = UUID()
        var endpoint: SceneApprovalEndpoint { .init(directory: root.appending(path: "ipc")) }

        @MainActor static func make() async throws -> Self {
            let root = URL(filePath: "/private/tmp/sai-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            do {
                let package = ProjectPackage.empty()
                let canon = try #require(package.graph.canonRevisionIDs.first)
                let line = UUID()
                let episode = Episode(id: UUID(), brief: .init(text: "Offline review", productName: "Fixture"),
                                      canonRevisionID: canon, shots: [FrameRange(start: 0, end: 2), .init(start: 2, end: 900)].map {
                    Shot(id: UUID(), range: $0, visual: .init(template: .productCard, palette: .neutral,
                                                            layers: [.accent, .productName]))
                }, editions: [.en, .vi].map { CutEdition(language: $0, script: [.init(id: line, text: "Fixture")]) })
                let url = root.appending(path: "Fixture.camstudio")
                let saved = try ProjectPackageIO.save(try packageWithEpisode(episode, extending: package), to: url, expecting: nil)
                let document = StudioDocument(package: saved, documentURL: url)
                let token = saved.graph.project.saveToken
                try await document.apply(snapshot: .init(package: saved, publicationToken: token,
                                                          openedToken: token, documentURL: url), previous: nil)
                return Self(root: root, url: url, saved: saved, document: document, episode: episode)
            } catch {
                try? FileManager.default.removeItem(at: root)
                throw error
            }
        }

        func clean() { try? FileManager.default.removeItem(at: root) }

        func connect() async throws -> SceneApprovalSocket {
            try await endpoint.connect(until: .now + .seconds(5))
        }

        func request() -> SceneApprovalRequestMessage {
            let scene = SceneV1(style: .review, palette: ["#101010", "#F5F5F5"], background: .init(top: "p0", bottom: "p0"),
                                nodes: [.init(id: "title", kind: .text, x: 0.5, y: 0.4, slot: .productName,
                                              size: 0.08, color: "p1", align: .center, weight: .bold)])
            let bytes = scene.canonicalBytes
            let project = saved.graph.project
            return .init(requestID: UUID(), packagePath: url.path, projectID: project.id, episodeID: episode.id,
                         shotID: episode.shots[0].id, baseRevisionID: project.headRevisionID, saveToken: project.saveToken,
                         sceneDigest: Asset.sha256(of: bytes), sceneBase64: bytes.base64EncodedString())
        }
    }
}
