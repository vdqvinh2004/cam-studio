import CryptoKit
import Foundation
import StudioProviders
import SwiftUI

/// The exact inputs shown on the approval sheet. A call with different inputs needs a new approval.
struct SceneApprovalInputs: Codable, Equatable, Sendable {
    let shotBrief: String
    let approvedFacts: [String]
    let characterNames: [String]
    let permittedPoseExpressionIDs: [String]

    init(shotBrief: String, approvedFacts: [String] = [], characterNames: [String] = [],
         permittedPoseExpressionIDs: [String] = []) {
        self.shotBrief = shotBrief
        self.approvedFacts = approvedFacts
        self.characterNames = characterNames
        self.permittedPoseExpressionIDs = permittedPoseExpressionIDs
    }

    var fingerprint: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = (try? encoder.encode(self)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// One shown scene batch: one shot on one route with the exact inputs displayed to the user.
struct SceneApprovalRequest: Identifiable, Equatable, Sendable {
    let id: UUID
    let route: ProviderRoute
    let shotID: UUID
    let baseRevisionID: UUID
    let style: StyleRelease.Style
    let inputs: SceneApprovalInputs

    init(id: UUID = UUID(), route: ProviderRoute, shotID: UUID, baseRevisionID: UUID,
         style: StyleRelease.Style, inputs: SceneApprovalInputs) {
        self.id = id
        self.route = route
        self.shotID = shotID
        self.baseRevisionID = baseRevisionID
        self.style = style
        self.inputs = inputs
    }

    var callCap: Int { SceneApprovalBatch.callCap }
    var dataFingerprint: String { inputs.fingerprint }
}

/// One approval covers one shown batch: one draft plus at most two follow-ups (cap 3).
/// Another route or vendor, changed inputs, or a call past the cap is refused; nothing is sent by this type.
struct SceneApprovalBatch: Equatable, Sendable {
    static let callCap = 3
    static let followUpCap = 2

    let requestID: UUID
    let shotID: UUID
    let baseRevisionID: UUID
    let route: ProviderRoute
    let dataFingerprint: String
    private(set) var draftCalls = 0
    private(set) var followUpCalls = 0
    private(set) var isClosed = false

    init(approving request: SceneApprovalRequest) {
        requestID = request.id
        shotID = request.shotID
        baseRevisionID = request.baseRevisionID
        route = request.route
        dataFingerprint = request.dataFingerprint
    }

    var callsUsed: Int { draftCalls + followUpCalls }
    var callsRemaining: Int { max(0, Self.callCap - callsUsed) }

    /// Admits one call only for this batch's exact route and shown inputs, within one draft and two follow-ups.
    mutating func claimCall(route: ProviderRoute, dataFingerprint: String, followUp: Bool) -> Bool {
        guard !isClosed else { return false }
        guard route == self.route, dataFingerprint == self.dataFingerprint else {
            isClosed = true
            return false
        }
        guard callsUsed < Self.callCap else { return false }
        if followUp {
            guard draftCalls == 1, followUpCalls < Self.followUpCap else { return false }
            followUpCalls += 1
        } else {
            guard draftCalls == 0 else { return false }
            draftCalls += 1
        }
        return true
    }

    mutating func cancel() { isClosed = true }
}

/// Approval sheet for one scene shot request: route, cap 3, follow-ups and data sent.
/// Approve returns one batch; decline returns nothing and sends nothing.
struct SceneApprovalSheet: View {
    let request: SceneApprovalRequest
    let onApprove: (SceneApprovalBatch) -> Void
    let onDecline: () -> Void
    @State private var decided = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(studioText("Generate a scene for this shot?"))
                .font(.title2)
                .accessibilityAddTraits(.isHeader)
            LabeledContent(studioText("Provider route"), value: routeLabel)
                .accessibilityIdentifier("camstudio.sceneApproval.route")
            LabeledContent(studioText("Calls allowed"),
                           value: String(format: studioText("Up to %d calls per shot"), request.callCap))
                .accessibilityIdentifier("camstudio.sceneApproval.cap")
            Text(studioText("One draft call and up to two follow-up calls to fix validation errors or revise the scene using text feedback."))
            Text(studioText("Calls beyond the shown cap, on another route or vendor, or with new data need a new approval."))
            Divider()
            Text(studioText("Data sent"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            dataRow(studioText("Shot brief"), request.inputs.shotBrief)
            dataRow(studioText("Selected approved facts"), list(request.inputs.approvedFacts))
            dataRow(studioText("Approved character names"), list(request.inputs.characterNames))
            dataRow(studioText("Permitted pose and expression IDs"), list(request.inputs.permittedPoseExpressionIDs))
            Text(studioText("Follow-ups also send the previous scene and validation findings or text feedback."))
            Text(studioText("No images or attachments are sent."))
            Text(studioText("Calls may use your included subscription quota; no paid credits or extra usage are authorized."))
            Text(studioText("You can cancel at any time to stop further calls. Nothing is applied until you accept a valid scene."))
            HStack {
                Spacer()
                Button(studioText("Decline"), role: .cancel) { decline() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(decided)
                    .accessibilityLabel(studioText("Decline"))
                    .accessibilityIdentifier("camstudio.sceneApproval.decline")
                Button(String(format: studioText("Approve Up to %d Calls"), request.callCap)) { approve() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(decided)
                    .accessibilityLabel(String(format: studioText("Approve Up to %d Calls"), request.callCap))
                    .accessibilityIdentifier("camstudio.sceneApproval.approve")
            }
        }
        .padding(20)
        .frame(minWidth: 460, idealWidth: 560)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(studioText("Scene generation approval"))
    }

    private var routeLabel: String {
        "\(request.route.provider.displayName) — \(request.route.capability.rawValue)"
    }

    private func list(_ values: [String]) -> String {
        values.isEmpty ? studioText("None") : values.joined(separator: ", ")
    }

    private func dataRow(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.subheadline.weight(.semibold))
            Text(value.isEmpty ? studioText("None") : value)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }

    private func approve() {
        guard !decided else { return }
        decided = true
        onApprove(SceneApprovalBatch(approving: request))
    }

    private func decline() {
        guard !decided else { return }
        decided = true
        onDecline()
    }
}
