import CryptoKit
import Darwin
import Foundation
import os

public enum ProviderVendor: String, CaseIterable, Sendable {
    case claude, codex, opencode, pi

    public var termsURL: URL {
        switch self {
        case .claude: URL(string: "https://www.anthropic.com/legal/consumer-terms")!
        case .codex: URL(string: "https://openai.com/policies/terms-of-use/")!
        case .opencode: URL(string: "https://opencode.ai/legal/terms-of-service")!
        case .pi: URL(string: "https://pi.dev/terms")!
        }
    }
}

public enum ProviderCapability: String, Sendable {
    case text, still, scene

    var timeout: Duration {
        switch self {
        case .text: .seconds(120)
        case .still: .seconds(300)
        case .scene: .seconds(240)
        }
    }
}

public struct ProviderRoute: Equatable, Hashable, Sendable {
    public let provider: ProviderVendor
    public let capability: ProviderCapability

    public init?(provider: ProviderVendor, capability: ProviderCapability) {
        switch (provider, capability) {
        case (.pi, .scene), (.claude, .scene), (.codex, _), (.claude, .text), (.opencode, .text): break
        default: return nil
        }
        self.provider = provider
        self.capability = capability
    }
}

public enum ProviderAvailability: Equatable, Sendable {
    case missing, detected, unsupported, notCleared, signInNeeded, ready, quotaBlocked
}

public enum ProviderFailure: Error, Equatable, Sendable {
    case missing, unsupported, signInNeeded, notCleared, denied, quotaBlocked, refused
    case busy, providerUnavailable, timeout, cancelled, unknownCompletion, ownershipUncertain
    case invalidOutput(reason: ProviderOutputDiagnostic?)
    case invalidShotRanges(ProviderOutputDiagnostic), wrongScriptLineCount(ProviderOutputDiagnostic)

    public static var invalidOutput: Self { .invalidOutput(reason: nil) }

    package static func invalidOutput(at path: String, rule: String) -> Self {
        .invalidOutput(reason: .init(path: path, rule: rule))
    }
}

/// Only schema-owned names, indexes and fixed rule text; never provider values or unknown keys.
public struct ProviderOutputDiagnostic: Equatable, Sendable, CustomStringConvertible {
    public let path: String
    public let rule: String
    public var description: String { "\(path): \(rule)" }
}

public enum ProviderPurpose: Sendable {
    case plan, edit, still, qualification, characterPropose, scoreCompose
    case sceneDraft, sceneRepair, sceneRevise, sceneQualification

    var capability: ProviderCapability {
        switch self {
        case .plan, .edit, .qualification, .characterPropose, .scoreCompose: .text
        case .still: .still
        case .sceneDraft, .sceneRepair, .sceneRevise, .sceneQualification: .scene
        }
    }

    /// Fixed local safety probes: no creative data, no scene call budget, no per-call identity binding.
    var isQualification: Bool { self == .qualification || self == .sceneQualification }
}

/// Current Settings choices. Rebuild from the current preferences for every operation.
/// `paidFallbackDisabled` is the user's explicit confirmation of no vendor paid rollover,
/// not a statement inferred from CLI presence or the absence of an API key.
public struct ProviderAuthorization: Equatable, Sendable {
    public let route: ProviderRoute
    public let termsRead: Bool
    public let enabled: Bool
    public let paidFallbackDisabled: Bool
    public let cliIdentity: ProviderCLIIdentity?

    public init(route: ProviderRoute, termsRead: Bool, enabled: Bool, paidFallbackDisabled: Bool,
                cliIdentity: ProviderCLIIdentity? = nil) {
        self.route = route
        self.termsRead = termsRead
        self.enabled = enabled
        self.paidFallbackDisabled = paidFallbackDisabled
        self.cliIdentity = cliIdentity
    }

    func failure(for route: ProviderRoute) -> ProviderFailure? {
        guard self.route == route, termsRead, enabled else { return .denied }
        return paidFallbackDisabled ? nil : .notCleared
    }
}

public enum ProviderProgress: Sendable {
    case running, receivingOutput
}

/// Binds one follow-up operation to the exact prior reply and the one approved batch snapshot.
public struct SceneFollowUpBinding: Equatable, Sendable {
    public let priorOperationID: UUID
    public let priorReplyDigest: String
    public let draftOperationID: UUID

    public init(priorOperationID: UUID, priorReplyDigest: String, draftOperationID: UUID) {
        self.priorOperationID = priorOperationID
        self.priorReplyDigest = priorReplyDigest
        self.draftOperationID = draftOperationID
    }
}

public struct ProviderOperation: Equatable, Sendable {
    public let id: UUID
    public let baseRevisionID: UUID
    public let route: ProviderRoute
    public let purpose: ProviderPurpose
    public let prompt: String
    public let attachmentDigests: [String]
    public let followUpBinding: SceneFollowUpBinding?

    public init(id: UUID, baseRevisionID: UUID, route: ProviderRoute, purpose: ProviderPurpose,
                prompt: String, attachmentDigests: [String] = [], followUpBinding: SceneFollowUpBinding? = nil) {
        self.id = id
        self.baseRevisionID = baseRevisionID
        self.route = route
        self.purpose = purpose
        self.prompt = prompt
        self.attachmentDigests = attachmentDigests
        self.followUpBinding = followUpBinding
    }
}

/// A scene payload extracted from the settled terminal for an admitted operation. The Providers
/// adapter (T030/T051), not the app, constructs this after checking the terminal envelope.
package struct ProviderSceneReply: Sendable {
    package let operationID: UUID
    package let payload: Data

    package init(operationID: UUID, payload: Data) {
        self.operationID = operationID
        self.payload = payload
    }
}

/// Construct only after showing the exact operation and subscription quota notice and receiving affirmative consent.
/// Every approval is subscription-only with no paid extras or fallback, and is never serialized.
public final class ProviderConsent: Sendable {
    private let operation: ProviderOperation
    private let expiry: ContinuousClock.Instant
    private let consumed = OSAllocatedUnfairLock(initialState: false)
    private let sceneIdentity: ProviderCLIIdentity?
    private let startSceneCall: (@Sendable () -> Bool)?
    private let sceneSpawned: (@Sendable () -> Void)?
    private let sceneNotStarted: (@Sendable () -> Void)?

    public init(approving operation: ProviderOperation, validFor: Duration = .seconds(60)) {
        self.operation = operation
        expiry = ContinuousClock.now.advanced(by: min(validFor, .seconds(300)))
        sceneIdentity = nil
        startSceneCall = nil
        sceneSpawned = nil
        sceneNotStarted = nil
    }

    /// `start` reserves the call and may refuse it. `spawned` fires once the child process exists, so a
    /// call count can follow real launches; `notStarted` fires when a reserved call never launched
    /// (busy admission, timeout, cancel, scratch or spawn failure) so the reservation can be released.
    package init(approvingScene operation: ProviderOperation, identity: ProviderCLIIdentity,
                 start: @escaping @Sendable () -> Bool,
                 spawned: (@Sendable () -> Void)? = nil, notStarted: (@Sendable () -> Void)? = nil) {
        self.operation = operation
        expiry = ContinuousClock.now.advanced(by: .seconds(60))
        sceneIdentity = identity
        startSceneCall = start
        sceneSpawned = spawned
        sceneNotStarted = notStarted
    }

    func reportSpawned() { sceneSpawned?() }
    func reportNotStarted() { sceneNotStarted?() }

    func consume(for operation: ProviderOperation, executable: ExecutableIdentity? = nil) -> Bool {
        guard self.operation == operation,
              self.operation.prompt.utf8.elementsEqual(operation.prompt.utf8),
              operation.purpose.capability == operation.route.capability else { return false }
        if operation.purpose.isQualification {
            // A fixed probe never spends a scene call or carries a scene identity.
            guard sceneIdentity == nil, startSceneCall == nil else { return false }
        } else if operation.purpose.capability == .scene {
            guard let sceneIdentity, let executable,
                  sceneIdentity == ProviderCLIIdentity(executable: executable, version: sceneIdentity.version) else { return false }
        }
        return consumed.withLock { used in
            guard !used, ContinuousClock.now < expiry, startSceneCall?() ?? (sceneIdentity == nil) else { return false }
            used = true
            return true
        }
    }
}

struct ExecutableIdentity: Equatable, Sendable {
    let url: URL
    let digest: SHA256.Digest
    let owner: uid_t
    let architecture: CLIArchitecture
    private let file: FileStamp
    var runtimeSHA256: String? = nil

    func matchesCurrentFile() -> Bool {
        var fileIdentity = self
        fileIdentity.runtimeSHA256 = nil
        return Self.inspect(url) == fileIdentity
    }

    private struct FileStamp: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let modified: Int
        let modifiedNS: Int
        let changed: Int
        let changedNS: Int

        init(_ value: stat) {
            device = value.st_dev
            inode = value.st_ino
            size = value.st_size
            (modified, modifiedNS) = (value.st_mtimespec.tv_sec, value.st_mtimespec.tv_nsec)
            (changed, changedNS) = (value.st_ctimespec.tv_sec, value.st_ctimespec.tv_nsec)
        }
    }

    static func canonical(_ url: URL) -> URL? {
        guard url.isFileURL, url.path.hasPrefix("/"), !url.path.utf8.contains(0), let path = realpath(url.path, nil) else { return nil }
        defer { free(path) }
        guard let text = String(validatingCString: path) else { return nil }
        return URL(filePath: text)
    }

    static func inspect(_ url: URL) -> Self? {
        guard let canonical = canonical(url) else { return nil }
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, valid(info), access(url.path, X_OK) == 0 else { return nil }
        let stamp = FileStamp(info)
        let owner = info.st_uid
        let architecture = CLIArchitecture.inspect(fd, size: info.st_size)
        var hash = SHA256()
        var bytes = [UInt8](repeating: 0, count: 64 * 1024)
        var remaining = stamp.size
        while remaining > 0 {
            guard !Task.isCancelled else { return nil }
            let count = read(fd, &bytes, min(bytes.count, Int(remaining)))
            if count == -1 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            hash.update(data: bytes.prefix(count))
            remaining -= off_t(count)
        }
        guard lstat(canonical.path, &info) == 0, valid(info), FileStamp(info) == stamp else { return nil }
        return Self(url: canonical, digest: hash.finalize(), owner: owner, architecture: architecture, file: stamp)
    }

    private static func valid(_ value: stat) -> Bool {
        value.st_mode & S_IFMT == S_IFREG && value.st_mode & 0o7022 == 0
            && value.st_size > 0 && value.st_size <= 512 * 1024 * 1024
            && (value.st_uid == getuid() || value.st_uid == 0)
    }
}
