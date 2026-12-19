import Darwin
import Foundation
import StudioProject
import Testing

@Suite struct SceneApprovalSocketTests {
    @Test func privateEndpointExchangesAFrameWithVerifiedPeerAndRefusesASecondListener() async throws {
        let root = URL(filePath: "/private/tmp").appending(path: "cs-wire-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let endpoint = SceneApprovalEndpoint(directory: root.appending(path: "broker"))
        let listener = try SceneApprovalListener(endpoint: endpoint)
        #expect(throws: SceneApprovalSocketError.self) { try SceneApprovalListener(endpoint: endpoint) }

        var attributes = stat()
        #expect(lstat(endpoint.socketURL.path, &attributes) == 0)
        #expect(attributes.st_uid == geteuid())
        #expect(attributes.st_mode & 0o777 == 0o600)

        let until = ContinuousClock.now + .seconds(3)
        async let accepted = listener.accept()
        let client = try await endpoint.connect(until: until)
        let server = try await accepted
        let request = SceneApprovalClientMessage.redeem(.init(requestID: UUID(), token: String(repeating: "A", count: 43)))
        try await client.send(SceneApprovalProtocol.encode(request), until: until)
        let frame = try #require(try await server.receive(until: until))
        #expect(try SceneApprovalProtocol.decodeClient(frame) == request)
        #expect(try await server.peerUserID() == geteuid())
        await client.close()
        #expect(try await server.receive(until: until) == nil)
        await server.close()
        await listener.close()
    }
}
