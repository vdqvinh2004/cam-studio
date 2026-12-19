import Foundation
import StudioCLI
import StudioCore
import StudioProject
import Testing

@Suite struct AcceptCommandTests {
    enum Script: CaseIterable {
        case applied, declined, beforeGrantLoss, afterRedeemLoss, wrongResult, wrongGrant, postRedeemRefusal
        case unsolicitedSuccess, pipelinedSuccess

        var expectedError: CommandCode? {
            switch self {
            case .applied: nil
            case .declined: .confirmationDenied
            case .beforeGrantLoss: .appUnavailable
            case .afterRedeemLoss, .wrongResult: .acceptanceUnconfirmed
            case .wrongGrant, .unsolicitedSuccess, .pipelinedSuccess: .confirmationInvalid
            case .postRedeemRefusal: .staleBase
            }
        }
    }

    @Test(arguments: Script.allCases)
    func sendsCanonicalRequestAndClassifiesTerminalAndAmbiguousReplies(_ script: Script) async throws {
        let fixture = try CommandFixture()
        let root = URL(filePath: "/private/tmp").appending(path: "cs-accept-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appending(path: "Review.camstudio")
        try fixture.writeSavedPackage(to: package)
        let raw = root.appending(path: "scene.json")
        let source = fixture.candidate().canonicalBytes
        let canonical = try SceneV1.decode(source).canonicalBytes
        try (Data(" \n".utf8) + source + Data("\n".utf8)).write(to: raw)
        let endpoint = SceneApprovalEndpoint(directory: root.appending(path: "broker"))
        let listener = try SceneApprovalListener(endpoint: endpoint)
        let project = fixture.package.graph.project
        let episodeID = fixture.episodeID, shotID = fixture.sceneShotID
        let head = UUID()
        let server = Task {
            let connection = try await listener.accept()
            let deadline = ContinuousClock.now + .seconds(5)
            do {
                let requestFrame = try #require(try await connection.receive(until: deadline))
                guard case let .request(request) = try SceneApprovalProtocol.decodeClient(requestFrame) else {
                    throw SceneApprovalProtocol.Refusal.message
                }
                #expect(request.packagePath == package.path)
                #expect(request.projectID == project.id)
                #expect(request.episodeID == episodeID)
                #expect(request.shotID == shotID)
                #expect(request.baseRevisionID == project.headRevisionID)
                #expect(request.saveToken == project.saveToken)
                #expect(request.sceneDigest == Asset.sha256(of: canonical))
                #expect(request.sceneBase64 == canonical.base64EncodedString())
                let success = SceneApprovalBrokerResult.success(.init(outcome: "applied", revisionID: head,
                                                                      renderAssetDigest: String(repeating: "a", count: 64)))
                switch script {
                case .beforeGrantLoss: break
                case .declined, .unsolicitedSuccess:
                    let result: SceneApprovalBrokerResult = script == .declined ? .failure(.confirmationDenied) : success
                    try await connection.send(SceneApprovalProtocol.encode(.result(.init(requestID: request.requestID, result: result))),
                                              until: deadline)
                case .pipelinedSuccess:
                    let grant = SceneApprovalGrantMessage(requestID: request.requestID, token: String(repeating: "A", count: 43))
                    let result = SceneApprovalResultMessage(requestID: request.requestID, result: success)
                    try await connection.send(SceneApprovalProtocol.encode(.grant(grant)) + SceneApprovalProtocol.encode(.result(result)),
                                              until: deadline)
                    #expect(try await connection.receive(until: deadline) == nil)
                default:
                    let token = String(repeating: "A", count: 43)
                    let grant = SceneApprovalGrantMessage(requestID: script == .wrongGrant ? UUID() : request.requestID, token: token)
                    try await connection.send(SceneApprovalProtocol.encode(.grant(grant)), until: deadline)
                    let redemption = try await connection.receive(until: deadline)
                    if script == .wrongGrant {
                        #expect(redemption == nil)
                    } else {
                        let frame = try #require(redemption)
                        #expect(try SceneApprovalProtocol.decodeClient(frame) == .redeem(.init(requestID: request.requestID, token: token)))
                        if script != .afterRedeemLoss {
                            let result: SceneApprovalBrokerResult = script == .postRedeemRefusal ? .failure(.staleBase) : success
                            let id = script == .wrongResult ? UUID() : request.requestID
                            try await connection.send(SceneApprovalProtocol.encode(.result(.init(requestID: id, result: result))), until: deadline)
                        }
                    }
                }
                await connection.close()
            } catch {
                await connection.close()
                throw error
            }
        }
        defer { server.cancel() }
        let args = [package.path, "--episode", episodeID.uuidString, "--shot", shotID.uuidString,
                    "--base", project.headRevisionID.uuidString, "--expect-token", project.saveToken.uuidString,
                    "--scene", raw.path]
        let manifest = package.appending(path: "manifest.json")
        let saved = try Data(contentsOf: manifest)
        let output = await AcceptCommand.execute(args, releasedStyles: [.flat], endpoint: endpoint)
        #expect(output.error?.code == script.expectedError)
        if script == .applied {
            let object = try #require(JSONSerialization.jsonObject(with: output.encoded()) as? [String: Any])
            let result = try #require(object["result"] as? [String: Any])
            #expect(result["outcome"] as? String == "applied")
            #expect(result["revisionID"] as? String == head.uuidString)
        }
        #expect(try Data(contentsOf: manifest) == saved)
        #expect(!String(decoding: output.encoded(), as: UTF8.self).contains(String(repeating: "A", count: 43)))
        try await server.value
        await listener.close()
    }

    @Test func staleBaseRefusesBeforeContactingTheBroker() async throws {
        let fixture = try CommandFixture()
        let root = URL(filePath: "/private/tmp").appending(path: "cs-stale-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let package = root.appending(path: "Review.camstudio")
        try fixture.writeSavedPackage(to: package)
        let raw = root.appending(path: "scene.json")
        try fixture.candidate().canonicalBytes.write(to: raw)
        let args = [package.path, "--episode", fixture.episodeID.uuidString, "--shot", fixture.sceneShotID.uuidString,
                    "--base", UUID().uuidString, "--expect-token", fixture.package.graph.project.saveToken.uuidString,
                    "--scene", raw.path]
        let output = await AcceptCommand.execute(args, releasedStyles: [.flat],
                                                 endpoint: .init(directory: root.appending(path: "missing")))
        #expect(output.error?.code == .staleBase)
    }
}
