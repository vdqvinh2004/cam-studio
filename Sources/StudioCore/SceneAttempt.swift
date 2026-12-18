import Foundation

/// One scene generation request: at most three provider calls, ending in one terminal outcome.
/// Approval is app-local (001 `Attempt.consent`); this value is not accepted history.
public struct SceneAttempt: Codable, Equatable, Sendable {
    public enum Outcome: String, Codable, CaseIterable, Sendable {
        case candidate, failed, cancelled, unknown
    }

    public enum Failure: Error, Equatable, Sendable {
        case callCapReached, terminalOutcome
    }

    public let requestID: UUID
    public let baseRevisionID: UUID
    public let shotID: UUID
    public let style: SceneStyle
    public private(set) var callsUsed: Int
    public private(set) var outcome: Outcome?

    /// One draft call plus at most two follow-ups (OD-2, FR-011).
    public var callCap: Int { 3 }
    public var isTerminal: Bool { outcome != nil }

    public init(requestID: UUID, baseRevisionID: UUID, shotID: UUID, style: SceneStyle) {
        self.requestID = requestID
        self.baseRevisionID = baseRevisionID
        self.shotID = shotID
        self.style = style
        callsUsed = 0
        outcome = nil
    }

    public mutating func recordCall() throws {
        guard !isTerminal else { throw Failure.terminalOutcome }
        guard callsUsed < callCap else { throw Failure.callCapReached }
        callsUsed += 1
    }

    public mutating func finish(_ outcome: Outcome) throws {
        guard !isTerminal else { throw Failure.terminalOutcome }
        self.outcome = outcome
    }
}

/// A lint or critic finding: closed source and kind, target node and plain EN/VI text.
public struct Finding: Codable, Equatable, Sendable {
    public enum Source: String, Codable, CaseIterable, Sendable {
        case lint, critic
    }

    public enum Kind: String, Codable, CaseIterable, Sendable {
        case textOverflow, contrast, margin, offCanvas, overlap, empty
    }

    public let source: Source
    public let kind: Kind
    public let nodeID: String?
    public let text: LocalizedText

    public init(source: Source, kind: Kind, nodeID: String?, text: LocalizedText) {
        self.source = source
        self.kind = kind
        self.nodeID = nodeID
        self.text = text
    }
}

/// A validated scene awaiting accept or discard, with at most one candidate per shot.
/// Commits only against the unchanged base head.
public struct Candidate: Equatable, Sendable {
    public enum Failure: Error, Equatable, Sendable {
        case validationFailed, staleBase
    }

    public let shotID: UUID
    public let baseRevisionID: UUID
    public let scene: SceneV1
    public let sceneDigest: String
    public let validation: ValidationReport

    public init(shotID: UUID, baseRevisionID: UUID, scene: SceneV1, validation: ValidationReport) throws {
        guard validation.isPass else { throw Failure.validationFailed }
        self.shotID = shotID
        self.baseRevisionID = baseRevisionID
        self.scene = scene
        self.validation = validation
        sceneDigest = Asset.sha256(of: scene.canonicalBytes)
    }

    public func accept(acceptedHead: UUID) throws -> SceneV1 {
        guard acceptedHead == baseRevisionID else { throw Failure.staleBase }
        return scene
    }

    public struct Store: Equatable, Sendable {
        private var candidates: [UUID: Candidate] = [:]

        public init() {}

        public var isEmpty: Bool { candidates.isEmpty }
        public var count: Int { candidates.count }

        /// Keeps one candidate per shot and returns the replaced candidate, if any.
        public mutating func offer(_ candidate: Candidate) -> Candidate? {
            candidates.updateValue(candidate, forKey: candidate.shotID)
        }

        public func candidate(for shotID: UUID) -> Candidate? { candidates[shotID] }

        public mutating func discardStale(acceptedHead: UUID) -> [Candidate] {
            let stale = candidates.values
                .filter { $0.baseRevisionID != acceptedHead }
                .sorted { $0.shotID.uuidString < $1.shotID.uuidString }
            for candidate in stale { candidates.removeValue(forKey: candidate.shotID) }
            return stale
        }

        public mutating func discard(shotID: UUID) -> Candidate? {
            candidates.removeValue(forKey: shotID)
        }
    }
}
