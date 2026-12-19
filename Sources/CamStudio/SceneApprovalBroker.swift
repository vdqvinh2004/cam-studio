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

/// Local same-login connection boundary. The real app transport owns socket and peer credential checks;
/// broker tests inject a scripted in-memory implementation.
protocol SceneApprovalTransport: Sendable {
    func handshake() async throws -> SceneApprovalPeerIdentity
    func receive() async throws -> SceneApprovalClientMessage?
    func send(_ message: SceneApprovalServerMessage) async throws
    func isConnected() async -> Bool
    func close() async
}

private struct LocalSceneApprovalTransport: SceneApprovalTransport {
    let socket: SceneApprovalSocket

    func handshake() async throws -> SceneApprovalPeerIdentity {
        .init(userID: try await socket.peerUserID(), isValid: true)
    }

    func receive() async throws -> SceneApprovalClientMessage? {
        guard let frame = try await socket.receive(until: .now + .seconds(30)) else { return nil }
        return try SceneApprovalProtocol.decodeClient(frame)
    }

    func send(_ message: SceneApprovalServerMessage) async throws {
        try await socket.send(SceneApprovalProtocol.encode(message), until: .now + .seconds(5))
    }

    func isConnected() async -> Bool { await socket.isIdle() }
    func close() async { await socket.close() }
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
    let documentIdentity: ObjectIdentifier
    let expectedEditEpoch: UUID
    let deadline: ContinuousClock.Instant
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

    @MainActor private struct Prepared {
        let request: SceneApprovalRequestMessage
        let physicalPath: String
        let document: StudioDocument
        let epoch: UUID
        let target: Target
        let candidate: SceneCandidate
        let findings: [Finding]
        let isNoChange: Bool
        let diskIdentity: DiskIdentity
    }

    private struct DiskIdentity: Equatable {
        let device: dev_t
        let inode: ino_t
        let birthSeconds: Int
        let birthNanoseconds: Int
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
        case invalid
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

    /// The app composition root owns this task and cancels it when the app stops accepting requests.
    func serve(_ listener: SceneApprovalListener) async {
        await withTaskGroup(of: Void.self) { group in
            var count = 0
            while !Task.isCancelled {
                if count == 8 {
                    guard await group.next() != nil else { break }
                    count -= 1
                }
                guard let socket = try? await listener.accept() else { break }
                count += 1
                group.addTask { await self.serve(LocalSceneApprovalTransport(socket: socket)) }
            }
            group.cancelAll()
            await listener.close()
        }
    }

    private func run(_ transport: any SceneApprovalTransport) async {
        let peer: SceneApprovalPeerIdentity
        do {
            peer = try await transport.handshake()
        } catch {
            return
        }
        guard peer.isValid, peer.userID == expectedUserID else { return }

        let first = await waitFor(transport, until: .now + .seconds(30))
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
        let reviewDeadline = ContinuousClock.now + timing.review
        guard request.protocolVersion == SceneApprovalRequestMessage.protocolVersion,
              request.operation == SceneApprovalRequestMessage.operation,
              request.packagePath.hasPrefix("/") else {
            await sendResult(.failure(.confirmationInvalid), requestID: requestID, transport: transport)
            return
        }
        let physicalPath = Self.physicalPath(request.packagePath)
        guard physicalPath == request.packagePath, !physicalPath.utf8.contains(0) else {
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
        switch prepare(request, physicalPath: physicalPath) {
        case let .success(value):
            prepared = value
        case let .failure(code):
            await sendResult(.failure(code), requestID: requestID, transport: transport)
            return
        }

        let reviewContext = SceneApprovalReviewContext(
            requestID: requestID, physicalPackagePath: physicalPath, target: prepared.target,
            candidate: prepared.candidate, findings: prepared.findings, isNoChange: prepared.isNoChange)
        guard await transport.isConnected() else { return }
        guard ContinuousClock.now < reviewDeadline else {
            await sendResult(.failure(.confirmationExpired), requestID: requestID, transport: transport)
            return
        }
        let review = await runReview(reviewContext, transport: transport, until: reviewDeadline)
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
        if let issue = currentIssue(prepared) {
            await sendResult(.failure(issue), requestID: requestID, transport: transport)
            return
        }
        guard ContinuousClock.now < reviewDeadline else {
            await sendResult(.failure(.confirmationExpired), requestID: requestID, transport: transport)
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

        let redemption = await waitFor(transport, until: grant.deadline)
        guard case let .message(next) = redemption else {
            if case .timedOut = redemption {
                await sendResult(.failure(.confirmationExpired), requestID: requestID, transport: transport)
            }
            if case .invalid = redemption {
                await sendResult(.failure(.confirmationInvalid), requestID: requestID, transport: transport)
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
        if let refusal = Self.consume(&grant, redeem: redeem, prepared: prepared) {
            await sendResult(.failure(refusal), requestID: requestID, transport: transport)
            return
        }
        let applyDeadline = ContinuousClock.now + timing.apply

        let application = SceneApprovalApplication(
            requestID: requestID, physicalPackagePath: physicalPath, target: prepared.target,
            documentIdentity: grant.documentIdentity, expectedEditEpoch: grant.epoch, deadline: applyDeadline,
            candidate: prepared.candidate, findings: prepared.findings, isNoChange: prepared.isNoChange)
        switch await runApply(application, prepared: prepared, transport: transport) {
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

    private static func consume(_ grant: inout Grant, redeem: SceneApprovalRedeemMessage,
                                prepared: Prepared) -> CommandCode? {
        guard !grant.consumed else { return .confirmationInvalid }
        grant.consumed = true
        guard ContinuousClock.now < grant.deadline else { return .confirmationExpired }
        guard redeem.protocolVersion == SceneApprovalRequestMessage.protocolVersion,
              redeem.requestID == grant.requestID, grant.requestID == prepared.request.requestID,
              grant.physicalPath == prepared.physicalPath, grant.target == prepared.target,
              grant.sceneDigest == prepared.candidate.sceneDigest, grant.canonicalBytes == prepared.candidate.bytes,
              grant.documentIdentity == ObjectIdentifier(prepared.document), grant.epoch == prepared.epoch,
              tokensEqual(redeem.token, grant.token) else { return .confirmationInvalid }
        return nil
    }

    private func prepare(_ request: SceneApprovalRequestMessage, physicalPath: String) -> PrepareRace {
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

        guard let (diskIdentity, diskProject) = try? Self.savedManifest(at: physicalPath),
              Project.supportedFormatVersions.contains(diskProject.formatVersion) else {
            return PrepareRace.failure(.staleBase)
        }
        guard diskProject.id == request.projectID else { return PrepareRace.failure(.confirmationInvalid) }
        guard diskProject.headRevisionID == request.baseRevisionID,
              diskProject.saveToken == request.saveToken,
              document.recognizesSavedProject(diskProject, atPhysicalPath: physicalPath) else {
            return PrepareRace.failure(.staleBase)
        }
        guard document.head?.id == diskProject.headRevisionID,
              document.hasSavedContent(matching: diskProject.saveToken) else { return .failure(.documentBlocked) }

        guard request.sceneBase64.utf8.count <= 192 * 1024 else { return PrepareRace.failure(.invalidScene) }
        guard let raw = Data(base64Encoded: request.sceneBase64), raw.base64EncodedString() == request.sceneBase64 else {
            return PrepareRace.failure(.confirmationInvalid)
        }
        let released = Set(StyleRelease.offeredStyles().compactMap { SceneStyle(rawValue: $0.rawValue) })
        let photos = SceneProjectContext.eligiblePhotos(in: document.package, for: episode, canon: approved)
        let context = episode.sceneValidationContext(approvedFacts: approved.productFacts, assets: photos,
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
        let epoch = document.editEpoch
        let productName = episode.brief.productName
        let slots = episode.sceneTextSlots(approvedFacts: approved.productFacts)
        let lintInput = SceneLint.Input(productName: LocalizedText(en: productName, vi: productName),
                                        lines: slots.lines, facts: slots.facts,
                                        images: SceneLint.imageInfos(assets: photos, media: document.package.media))
        let findings = candidate.findings(with: lintInput)
        let isNoChange: Bool
        if let scene = shot.sceneLayer { isNoChange = scene == candidate.scene } else { isNoChange = false }
        let target = Target(projectID: request.projectID, episodeID: request.episodeID, shotID: request.shotID,
                            baseRevisionID: request.baseRevisionID, saveToken: request.saveToken)
        return .success(Prepared(request: request, physicalPath: physicalPath, document: document, epoch: epoch,
                                 target: target, candidate: candidate, findings: findings, isNoChange: isNoChange,
                                 diskIdentity: diskIdentity))
    }

    /// Recheck the live document, saved witness, active target and session generation before grant/apply.
    private func currentIssue(_ prepared: Prepared) -> CommandCode? {
        let matches = documents().filter { Self.physicalPath($0.url.path) == prepared.physicalPath }
        return currentIssue(documents: matches, physicalPath: prepared.physicalPath, request: prepared.request,
                                  document: prepared.document, expectedEpoch: prepared.epoch,
                                  diskIdentity: prepared.diskIdentity)
    }

    private func currentIssue(documents matches: [SceneApprovalOpenDocument], physicalPath: String,
                              request: SceneApprovalRequestMessage, document: StudioDocument,
                              expectedEpoch: UUID, diskIdentity: DiskIdentity) -> CommandCode? {
        guard matches.count <= 1 else { return .documentBlocked }
        guard let open = matches.first, open.document === document else { return .documentNotOpen }
        guard activity.activeKinds().isEmpty, !document.isAcceptingScene else { return .documentBlocked }
        guard let episode = document.activeEpisode, episode.id == request.episodeID else { return .documentBlocked }
        guard episode.shots.contains(where: { $0.id == request.shotID }) else { return .confirmationInvalid }
        if document.editEpoch != expectedEpoch { return .documentBlocked }
        guard let head = document.head, head.id == request.baseRevisionID else { return .staleBase }
        guard let (identity, diskProject) = try? Self.savedManifest(at: physicalPath), identity == diskIdentity else {
            return .staleBase
        }
        guard diskProject.id == request.projectID else { return .confirmationInvalid }
        guard diskProject.headRevisionID == request.baseRevisionID, diskProject.saveToken == request.saveToken,
              document.recognizesSavedProject(diskProject, atPhysicalPath: physicalPath) else { return .staleBase }
        return document.hasSavedContent(matching: diskProject.saveToken) ? nil : .documentBlocked
    }

    private static func savedManifest(at path: String) throws -> (DiskIdentity, Project) {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw ProjectPackageIO.Issue.unsafeFile }
        defer { Darwin.close(fd) }
        var info = stat(), volume = statfs()
        guard fstat(fd, &info) == 0, fstatfs(fd, &volume) == 0,
              volume.f_flags & UInt32(MNT_LOCAL) != 0 else { throw ProjectPackageIO.Issue.unsafeFile }
        let identity = DiskIdentity(device: info.st_dev, inode: info.st_ino, birthSeconds: info.st_birthtimespec.tv_sec,
                                    birthNanoseconds: info.st_birthtimespec.tv_nsec)
        return (identity, try ProjectPackageIO.manifest(in: fd))
    }

    private func waitFor(_ transport: any SceneApprovalTransport, until deadline: ContinuousClock.Instant) async -> TransportWait {
        guard ContinuousClock.now < deadline else { return .timedOut }
        return await withTaskGroup(of: TransportWait.self) { group in
            group.addTask {
                do {
                    if let message = try await transport.receive() { return .message(message) }
                    return .disconnected
                } catch is CancellationError {
                    return .cancelled
                } catch is SceneApprovalProtocol.Refusal {
                    return .invalid
                } catch SceneApprovalSocketError.deadline {
                    return .timedOut
                } catch {
                    return .disconnected
                }
            }
            group.addTask {
                do {
                    try await ContinuousClock().sleep(until: deadline)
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

    private func runReview(_ context: SceneApprovalReviewContext, transport: any SceneApprovalTransport,
                           until deadline: ContinuousClock.Instant) async -> ReviewRace {
        let reviewer = self.reviewer
        return await withTaskGroup(of: ReviewRace.self) { group in
            group.addTask {
                .decision(await reviewer(context))
            }
            group.addTask {
                await Self.waitForDisconnect(transport)
                return .cancelled
            }
            group.addTask {
                do {
                    try await ContinuousClock().sleep(until: deadline)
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

    private func runApply(_ application: SceneApprovalApplication, prepared: Prepared,
                          transport: any SceneApprovalTransport) async -> ApplyRace {
        return await withTaskGroup(of: ApplyRace.self) { group in
            group.addTask {
                await self.applyIfCurrent(application, prepared: prepared, transport: transport)
            }
            group.addTask {
                await Self.waitForDisconnect(transport)
                return .cancelled
            }
            group.addTask {
                do {
                    try await ContinuousClock().sleep(until: application.deadline)
                    return .expired
                } catch {
                    return .cancelled
                }
            }
            guard let first = await group.next() else { return .cancelled }
            group.cancelAll()
            if case .result = first { return first }
            // An apply that already committed wins over a racing timeout or disconnect.
            for await outcome in group {
                if case .result(.success) = outcome { return outcome }
            }
            return first
        }
    }

    private func applyIfCurrent(_ application: SceneApprovalApplication, prepared: Prepared,
                                transport: any SceneApprovalTransport) async -> ApplyRace {
        guard await transport.isConnected(), !Task.isCancelled else { return .cancelled }
        guard ContinuousClock.now < application.deadline else { return .expired }
        if let issue = currentIssue(prepared) { return .result(.failure(issue)) }
        return .result(await apply(application))
    }

    nonisolated private static func waitForDisconnect(_ transport: any SceneApprovalTransport) async {
        while !Task.isCancelled, await transport.isConnected() {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func sendResult(_ result: SceneApprovalBrokerResult, requestID: UUID,
                            transport: any SceneApprovalTransport) async {
        let message = SceneApprovalServerMessage.result(
            SceneApprovalResultMessage(requestID: requestID, result: result))
        try? await transport.send(message)
    }

    private static func physicalPath(_ path: String) -> String {
        guard path.hasPrefix("/"), !path.utf8.contains(0), let resolved = realpath(path, nil) else { return "" }
        defer { free(resolved) }
        return String(validatingCString: resolved) ?? ""
    }

    private static func makeToken() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<32).map { _ in UInt8.random(in: 0...255, using: &generator) }
        return SceneApprovalProtocol.encodeTokenBytes(Data(bytes))
    }

    private static func tokensEqual(_ left: String, _ right: String) -> Bool {
        let a = Array(left.utf8), b = Array(right.utf8)
        guard a.count == b.count else { return false }
        var difference: UInt8 = 0
        for index in a.indices { difference |= a[index] ^ b[index] }
        return difference == 0
    }
}
