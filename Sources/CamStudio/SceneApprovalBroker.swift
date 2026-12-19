import Darwin
import Foundation
import StudioCore
import StudioMedia
import StudioProject

/// Peer identity supplied by the local app-owned transport after endpoint/credential checks.
struct SceneApprovalPeerIdentity: Equatable, Sendable {
    let userID: uid_t
    let isValid: Bool
}

/// One `camstudio.accept.v1` request message already decoded from the length-prefixed wire frame.
struct SceneApprovalRequestMessage: Equatable, Sendable {
    static let protocolVersion = "camstudio.accept.v1"
    static let operation = "sceneAccept"

    var protocolVersion: String = SceneApprovalRequestMessage.protocolVersion
    var requestID: UUID
    var operation: String = SceneApprovalRequestMessage.operation
    var packagePath: String
    var projectID: UUID
    var episodeID: UUID
    var shotID: UUID
    var baseRevisionID: UUID
    var saveToken: UUID
    var sceneDigest: String
    var sceneBase64: String
}

struct SceneApprovalRedeemMessage: Equatable, Sendable {
    var protocolVersion: String = SceneApprovalRequestMessage.protocolVersion
    var requestID: UUID
    var token: String
}

enum SceneApprovalClientMessage: Equatable, Sendable {
    case request(SceneApprovalRequestMessage)
    case redeem(SceneApprovalRedeemMessage)
}

struct SceneApprovalGrantMessage: Equatable, Sendable {
    var protocolVersion: String = SceneApprovalRequestMessage.protocolVersion
    var requestID: UUID
    var token: String
}

enum SceneApprovalBrokerResult: Equatable, Sendable {
    case success(SceneApprovalAcceptanceOutcome)
    case failure(CommandCode)
}

struct SceneApprovalAcceptanceOutcome: Equatable, Sendable {
    let outcome: String
    let revisionID: UUID
    let renderAssetDigest: String?
}

struct SceneApprovalResultMessage: Equatable, Sendable {
    var protocolVersion: String = SceneApprovalRequestMessage.protocolVersion
    var requestID: UUID
    var result: SceneApprovalBrokerResult
}

enum SceneApprovalServerMessage: Equatable, Sendable {
    case grant(SceneApprovalGrantMessage)
    case result(SceneApprovalResultMessage)
}

/// Local same-login connection boundary. The real app transport owns socket socket/peer credential checks;
/// broker tests inject a scripted in-memory implementation.
protocol SceneApprovalTransport: Sendable {
    func handshake() async throws -> SceneApprovalPeerIdentity
    func receive() async throws -> SceneApprovalClientMessage?
    func send(_ message: SceneApprovalServerMessage) async throws
    func isConnected() async -> Bool
    func close() async
}

struct SceneApprovalOpenDocument {
    let url: URL
    let document: StudioDocument
}

struct SceneApprovalReviewContext: Sendable {
    let requestID: UUID
    let physicalPackagePath: String
    let target: Target
    let candidate: SceneCandidate
    let findings: [Finding]
    let isNoChange: Bool
}

enum SceneApprovalReviewDecision: Equatable, Sendable {
    case approveOnce
    case decline
}

struct SceneApprovalApplication: Sendable {
    let requestID: UUID
    let physicalPackagePath: String
    let target: Target
    let candidate: SceneCandidate
    let findings: [Finding]
    let isNoChange: Bool
}

enum SceneApprovalApplyResult: Equatable, Sendable {
    case success(SceneApprovalAcceptanceOutcome)
    case failure(CommandCode)
}

/// Coordinates native review, one-use grant consumption and final admission for one app request.
@MainActor final class SceneApprovalBroker {
    struct Timing: Sendable {
        var review: Duration = .seconds(120)
        var redeem: Duration = .seconds(15)
        var apply: Duration = .seconds(120)

        init(review: Duration = .seconds(120), redeem: Duration = .seconds(15), apply: Duration = .seconds(120)) {
            self.review = review
            self.redeem = redeem
            self.apply = apply
        }
    }

    typealias Documents = @MainActor () -> [SceneApprovalOpenDocument]
    typealias Reviewer = @MainActor @Sendable (SceneApprovalReviewContext) async -> SceneApprovalReviewDecision
    typealias Apply = @MainActor @Sendable (SceneApprovalApplication) async -> SceneApprovalApplyResult

    private struct Prepared {
        let request: SceneApprovalRequestMessage
        let physicalPath: String
        let document: StudioDocument
        let epoch: UUID
        let target: Target
        let candidate: SceneCandidate
        let findings: [Finding]
        let isNoChange: Bool
    }

    private struct Grant {
        let token: String
        let requestID: UUID
        let physicalPath: String
        let target: Target
        let sceneDigest: String
        let canonicalBytes: Data
        let documentIdentity: ObjectIdentifier
        let epoch: UUID
        let deadline: ContinuousClock.Instant
        var consumed = false
    }

    private enum TransportWait {
        case message(SceneApprovalClientMessage)
        case timedOut
        case disconnected
        case cancelled
    }

    private enum ReviewRace {
        case decision(SceneApprovalReviewDecision)
        case expired
        case cancelled
    }

    private enum ApplyRace {
        case result(SceneApprovalApplyResult)
        case expired
        case cancelled
    }

    private enum PrepareRace {
        case success(Prepared)
        case failure(CommandCode)
    }

    private let documents: Documents
    private let reviewer: Reviewer
    private let apply: Apply
    private let activity: StudioActivity
    private let timing: Timing
    private let expectedUserID: uid_t
    private var activeRequests: [String: UUID] = [:]

    init(documents: @escaping Documents, reviewer: @escaping Reviewer, apply: @escaping Apply,
         activity: StudioActivity = .shared, timing: Timing = .init(), expectedUserID: uid_t = getuid()) {
        self.documents = documents
        self.reviewer = reviewer
        self.apply = apply
        self.activity = activity
        self.timing = timing
        self.expectedUserID = expectedUserID
    }

    /// Handle exactly one connection and one request per connection, then close it.
    func serve(_ transport: any SceneApprovalTransport) async {
        await run(transport)
        await transport.close()
    }

    private func run(_ transport: any SceneApprovalTransport) async {
        let peer: SceneApprovalPeerIdentity
        do {
            peer = try await transport.handshake()
        } catch {
            return
        }
        guard peer.isValid, peer.userID == expectedUserID else { return }

        let first = await waitFor(transport, timeout: nil)
        guard case let .message(message) = first else { return }
        let request: SceneApprovalRequestMessage
        switch message {
        case let .request(value):
            request = value
        case let .redeem(redeem):
            // A redemption can only use a grant issued on this authenticated connection.
            await sendResult(.failure(.confirmationInvalid), requestID: redeem.requestID, transport: transport)
            return
        }

        let requestID = request.requestID
        guard request.protocolVersion == SceneApprovalRequestMessage.protocolVersion,
              request.operation == SceneApprovalRequestMessage.operation,
              request.packagePath.hasPrefix("/") else {
            await sendResult(.failure(.confirmationInvalid), requestID: requestID, transport: transport)
            return
        }
        let physicalPath = Self.physicalPath(request.packagePath)
        guard !physicalPath.isEmpty else {
            await sendResult(.failure(.confirmationInvalid), requestID: requestID, transport: transport)
            return
        }
        if activeRequests[physicalPath] != nil {
            await sendResult(.failure(.documentBlocked), requestID: requestID, transport: transport)
            return
        }
        activeRequests[physicalPath] = requestID
        defer {
            if activeRequests[physicalPath] == requestID { activeRequests[physicalPath] = nil }
        }

        let prepared: Prepared
        switch await prepare(request, physicalPath: physicalPath, transport: transport) {
        case let .success(value):
            prepared = value
        case let .failure(code):
            await sendResult(.failure(code), requestID: requestID, transport: transport)
            return
        }

        let reviewContext = SceneApprovalReviewContext(
            requestID: requestID, physicalPackagePath: physicalPath, target: prepared.target,
            candidate: prepared.candidate, findings: prepared.findings, isNoChange: prepared.isNoChange)
        let review = await runReview(reviewContext)
        guard await transport.isConnected() else { return }
        switch review {
        case .expired:
            await sendResult(.failure(.confirmationExpired), requestID: requestID, transport: transport)
            return
        case .cancelled:
            return
        case let .decision(decision):
            guard decision == .approveOnce else {
                await sendResult(.failure(.confirmationDenied), requestID: requestID, transport: transport)
                return
            }
        }
        if let issue = await currentIssue(prepared) {
            await sendResult(.failure(issue), requestID: requestID, transport: transport)
            return
        }

        let token = Self.makeToken()
        var grant = Grant(token: token, requestID: requestID, physicalPath: physicalPath,
                          target: prepared.target, sceneDigest: prepared.candidate.sceneDigest,
                          canonicalBytes: prepared.candidate.bytes, documentIdentity: ObjectIdentifier(prepared.document),
                          epoch: prepared.epoch, deadline: ContinuousClock.now + timing.redeem)
        do {
            try await transport.send(.grant(SceneApprovalGrantMessage(requestID: requestID, token: token)))
        } catch {
            return
        }

        let redemption = await waitFor(transport, timeout: timing.redeem)
        guard case let .message(next) = redemption else {
            if case .timedOut = redemption {
                await sendResult(.failure(.confirmationExpired), requestID: requestID, transport: transport)
            }
            return
        }
        let redeem: SceneApprovalRedeemMessage
        switch next {
        case let .redeem(value):
            redeem = value
        case .request:
            await sendResult(.failure(.confirmationInvalid), requestID: requestID, transport: transport)
            return
        }
        guard redeem.protocolVersion == SceneApprovalRequestMessage.protocolVersion,
              redeem.requestID == requestID else {
            grant.consumed = true
            await sendResult(.failure(.confirmationInvalid), requestID: requestID, transport: transport)
            return
        }
        guard ContinuousClock.now < grant.deadline else {
            grant.consumed = true
            await sendResult(.failure(.confirmationExpired), requestID: requestID, transport: transport)
            return
        }
        guard Self.tokensEqual(redeem.token, grant.token) else {
            // Fail closed: an altered redemption invalidates the pending grant.
            grant.consumed = true
            await sendResult(.failure(.confirmationInvalid), requestID: requestID, transport: transport)
            return
        }
        guard !grant.consumed else {
            await sendResult(.failure(.confirmationInvalid), requestID: requestID, transport: transport)
            return
        }
        grant.consumed = true
        _ = grant

        guard await transport.isConnected() else { return }
        if let issue = await currentIssue(prepared) {
            await sendResult(.failure(issue), requestID: requestID, transport: transport)
            return
        }

        let application = SceneApprovalApplication(
            requestID: requestID, physicalPackagePath: physicalPath, target: prepared.target,
            candidate: prepared.candidate, findings: prepared.findings, isNoChange: prepared.isNoChange)
        switch await runApply(application) {
        case let .result(.success(outcome)):
            await sendResult(.success(outcome), requestID: requestID, transport: transport)
        case let .result(.failure(code)):
            await sendResult(.failure(code), requestID: requestID, transport: transport)
        case .expired:
            await sendResult(.failure(.deadlineExceeded), requestID: requestID, transport: transport)
        case .cancelled:
            return
        }
    }

    private func prepare(_ request: SceneApprovalRequestMessage, physicalPath: String,
                         transport: any SceneApprovalTransport) async -> PrepareRace {
        let matches = documents().filter { Self.physicalPath($0.url.path) == physicalPath }
        guard matches.count <= 1 else { return PrepareRace.failure(.documentBlocked) }
        guard let open = matches.first else { return PrepareRace.failure(.documentNotOpen) }
        let document = open.document
        guard document.package.graph.project.id == request.projectID else { return PrepareRace.failure(.confirmationInvalid) }
        guard activity.activeKinds().isEmpty, !document.isAcceptingScene else { return PrepareRace.failure(.documentBlocked) }
        guard let episode = document.activeEpisode, episode.id == request.episodeID else { return PrepareRace.failure(.documentBlocked) }
        guard let shot = episode.shots.first(where: { $0.id == request.shotID }) else { return PrepareRace.failure(.confirmationInvalid) }
        guard let canon = document.package.canon.first(where: { $0.id == episode.canonRevisionID }),
              let approved = try? canon.approved(assets: document.package.graph.assets) else {
            return PrepareRace.failure(.invalidPackage)
        }

        let diskBase: StudioDocument.DiskBase?
        do {
            diskBase = try await document.captureDiskBase()
        } catch {
            return PrepareRace.failure(.staleBase)
        }
        guard let diskBase, Self.physicalPath(diskBase.url.path) == physicalPath else {
            return PrepareRace.failure(.documentNotOpen)
        }
        guard let diskProject = try? ProjectPackageIO.manifestCoordinated(at: URL(filePath: physicalPath)),
              diskProject.formatVersion == Project.currentFormatVersion else {
            return PrepareRace.failure(.staleBase)
        }
        guard diskProject.id == request.projectID else { return PrepareRace.failure(.confirmationInvalid) }
        guard let head = document.head, head.id == diskProject.headRevisionID else { return PrepareRace.failure(.documentBlocked) }
        guard head.id == request.baseRevisionID, diskProject.headRevisionID == request.baseRevisionID,
              diskProject.saveToken == request.saveToken, diskBase.token == request.saveToken else {
            return PrepareRace.failure(.staleBase)
        }

        guard request.sceneBase64.utf8.count <= 192 * 1024 else { return PrepareRace.failure(.invalidScene) }
        guard let raw = Data(base64Encoded: request.sceneBase64), raw.base64EncodedString() == request.sceneBase64 else {
            return PrepareRace.failure(.confirmationInvalid)
        }
        let released = Set(StyleRelease.offeredStyles().compactMap { SceneStyle(rawValue: $0.rawValue) })
        let context = episode.sceneValidationContext(approvedFacts: approved.productFacts, assets: document.package.graph.assets,
                                                      characters: approved.characters, releasedStyles: released)
        let candidate: SceneCandidate
        do {
            candidate = try SceneCandidate.validate(raw, context: context)
        } catch {
            return PrepareRace.failure(.invalidScene)
        }
        guard candidate.sceneDigest == request.sceneDigest, raw == candidate.bytes else {
            return PrepareRace.failure(.confirmationInvalid)
        }
        if let issue = await currentIssue(documents: matches, physicalPath: physicalPath, request: request,
                                          document: document, expectedEpoch: nil) {
            return PrepareRace.failure(issue)
        }
        let epoch = document.editEpoch
        let productName = episode.brief.productName
        let slots = episode.sceneTextSlots(approvedFacts: approved.productFacts)
        let lintInput = SceneLint.Input(productName: LocalizedText(en: productName, vi: productName),
                                        lines: slots.lines, facts: slots.facts,
                                        images: SceneLint.imageInfos(assets: document.package.graph.assets,
                                                                     media: document.package.media))
        let findings = candidate.findings(with: lintInput)
        let isNoChange: Bool
        if let scene = shot.sceneLayer { isNoChange = scene == candidate.scene } else { isNoChange = false }
        let target = Target(projectID: request.projectID, episodeID: request.episodeID, shotID: request.shotID,
                            baseRevisionID: request.baseRevisionID, saveToken: request.saveToken)
        return .success(Prepared(request: request, physicalPath: physicalPath, document: document, epoch: epoch,
                                 target: target, candidate: candidate, findings: findings, isNoChange: isNoChange))
    }

    /// Recheck the live document, saved witness, active target and session generation before grant/apply.
    private func currentIssue(_ prepared: Prepared) async -> CommandCode? {
        let matches = documents().filter { Self.physicalPath($0.url.path) == prepared.physicalPath }
        return await currentIssue(documents: matches, physicalPath: prepared.physicalPath, request: prepared.request,
                                  document: prepared.document, expectedEpoch: prepared.epoch)
    }

    private func currentIssue(documents matches: [SceneApprovalOpenDocument], physicalPath: String,
                              request: SceneApprovalRequestMessage, document: StudioDocument,
                              expectedEpoch: UUID?) async -> CommandCode? {
        guard matches.count <= 1 else { return .documentBlocked }
        guard let open = matches.first, open.document === document else { return .documentNotOpen }
        guard activity.activeKinds().isEmpty, !document.isAcceptingScene else { return .documentBlocked }
        guard let episode = document.activeEpisode, episode.id == request.episodeID else { return .documentBlocked }
        guard episode.shots.contains(where: { $0.id == request.shotID }) else { return .confirmationInvalid }
        if let expectedEpoch, document.editEpoch != expectedEpoch { return .documentBlocked }
        guard let head = document.head, head.id == request.baseRevisionID else { return .staleBase }
        do {
            guard let base = try await document.captureDiskBase(),
                  Self.physicalPath(base.url.path) == physicalPath,
                  base.token == request.saveToken else { return .staleBase }
        } catch {
            return .staleBase
        }
        guard let diskProject = try? ProjectPackageIO.manifestCoordinated(at: URL(filePath: physicalPath)) else {
            return .staleBase
        }
        guard diskProject.id == request.projectID else { return .confirmationInvalid }
        guard diskProject.headRevisionID == request.baseRevisionID,
              diskProject.headRevisionID == document.head?.id,
              diskProject.saveToken == request.saveToken else {
            if diskProject.headRevisionID != request.baseRevisionID || diskProject.saveToken != request.saveToken {
                return .staleBase
            }
            return .documentBlocked
        }
        return nil
    }

    private func waitFor(_ transport: any SceneApprovalTransport, timeout: Duration?) async -> TransportWait {
        guard let timeout else {
            do {
                if let message = try await transport.receive() { return .message(message) }
                return .disconnected
            } catch is CancellationError {
                return .cancelled
            } catch {
                return .disconnected
            }
        }
        return await withTaskGroup(of: TransportWait.self) { group in
            group.addTask {
                do {
                    if let message = try await transport.receive() { return .message(message) }
                    return .disconnected
                } catch is CancellationError {
                    return .cancelled
                } catch {
                    return .disconnected
                }
            }
            group.addTask {
                do {
                    try await Task.sleep(for: timeout)
                    return .timedOut
                } catch {
                    return .cancelled
                }
            }
            for await first in group {
                group.cancelAll()
                return first
            }
            return .disconnected
        }
    }

    private func runReview(_ context: SceneApprovalReviewContext) async -> ReviewRace {
        let reviewer = self.reviewer
        let timeout = timing.review
        return await withTaskGroup(of: ReviewRace.self) { group in
            group.addTask {
                .decision(await reviewer(context))
            }
            group.addTask {
                do {
                    try await Task.sleep(for: timeout)
                    return .expired
                } catch {
                    return .cancelled
                }
            }
            for await first in group {
                group.cancelAll()
                return first
            }
            return .cancelled
        }
    }

    private func runApply(_ application: SceneApprovalApplication) async -> ApplyRace {
        let apply = self.apply
        let timeout = timing.apply
        return await withTaskGroup(of: ApplyRace.self) { group in
            group.addTask {
                .result(await apply(application))
            }
            group.addTask {
                do {
                    try await Task.sleep(for: timeout)
                    return .expired
                } catch {
                    return .cancelled
                }
            }
            for await first in group {
                group.cancelAll()
                return first
            }
            return .cancelled
        }
    }

    private func sendResult(_ result: SceneApprovalBrokerResult, requestID: UUID,
                            transport: any SceneApprovalTransport) async {
        let message = SceneApprovalServerMessage.result(
            SceneApprovalResultMessage(requestID: requestID, result: result))
        try? await transport.send(message)
    }

    private static func physicalPath(_ path: String) -> String {
        guard path.hasPrefix("/") else { return "" }
        let resolved = URL(filePath: path).standardizedFileURL.resolvingSymlinksInPath().path
        return resolved.hasPrefix("/") ? resolved : ""
    }

    private static func makeToken() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<32).map { _ in UInt8.random(in: 0...255, using: &generator) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func tokensEqual(_ left: String, _ right: String) -> Bool {
        let a = Array(left.utf8), b = Array(right.utf8)
        guard a.count == b.count else { return false }
        var difference: UInt8 = 0
        for index in a.indices { difference |= a[index] ^ b[index] }
        return difference == 0
    }
}
