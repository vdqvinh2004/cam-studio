import Foundation
import StudioProject
import Testing

@Suite struct SceneApprovalProtocolTests {
    private let requestID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    private let token = String(repeating: "A", count: 43)

    private func frame(_ json: String) -> Data {
        let bytes = Data(json.utf8)
        var length = UInt32(bytes.count).bigEndian
        return withUnsafeBytes(of: &length) { Data($0) } + bytes
    }

    @Test func grantAndRedeemUseTheVersionedLengthPrefixedObjects() throws {
        let json = """
        {"protocol":"camstudio.accept.v1","type":"grant","requestID":"\(requestID)","token":"\(token)"}
        """
        let expected = SceneApprovalServerMessage.grant(.init(requestID: requestID, token: token))
        #expect(try SceneApprovalProtocol.decodeServer(frame(json)) == expected)
        #expect(try SceneApprovalProtocol.decodeServer(SceneApprovalProtocol.encode(expected)) == expected)

        let redeem = SceneApprovalClientMessage.redeem(.init(requestID: requestID, token: token))
        #expect(try SceneApprovalProtocol.decodeClient(SceneApprovalProtocol.encode(redeem)) == redeem)
    }

    @Test func refusesUnknownDuplicateAndWrongVersionFieldsAndInvalidFrameLengths() throws {
        let prefix = """
        "protocol":"camstudio.accept.v1","type":"grant","requestID":"\(requestID)","token":"\(token)"
        """
        for json in ["{\(prefix),\"extra\":true}", "{\(prefix),\"to\\u006ben\":\"\(token)\"}",
                     "{\(prefix.replacingOccurrences(of: ".v1", with: ".v2"))}"] {
            #expect(throws: SceneApprovalProtocol.Refusal.self) { try SceneApprovalProtocol.decodeServer(frame(json)) }
        }
        #expect(throws: SceneApprovalProtocol.Refusal.self) {
            try SceneApprovalProtocol.decodeServer(frame("{\(prefix)}") + Data([0]))
        }
        #expect(throws: SceneApprovalProtocol.Refusal.self) {
            try SceneApprovalProtocol.payloadLength(Data([0, 3, 0, 1]))
        }
    }

    @Test func terminalEnvelopeMustMatchTheAcceptanceContract() throws {
        let json = """
        {"protocol":"camstudio.accept.v1","type":"result","requestID":"\(requestID)",
        "envelope":{"schema":"camstudio.v1","ok":false,
        "error":{"code":"confirmationDenied","exit":5,"issues":[],"issuesTruncated":false}}}
        """
        let expected = SceneApprovalServerMessage.result(.init(requestID: requestID, result: .failure(.confirmationDenied)))
        #expect(try SceneApprovalProtocol.decodeServer(frame(json)) == expected)
        #expect(throws: SceneApprovalProtocol.Refusal.self) {
            try SceneApprovalProtocol.decodeServer(frame(json.replacingOccurrences(of: "\"exit\":5", with: "\"exit\":0")))
        }
    }
}
