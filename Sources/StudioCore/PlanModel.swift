import Foundation

public enum EditionLanguage: String, Codable, Sendable {
    case en, vi
}

public struct EpisodeReference: Codable, Hashable, Sendable {
    public let episodeID: UUID
    public let revisionID: UUID

    public init(episodeID: UUID, revisionID: UUID) {
        self.episodeID = episodeID
        self.revisionID = revisionID
    }
}

/// Graph projection of an accepted episode version. The plan and media lanes validate its contents separately.
public struct EpisodeRecord: Equatable, Sendable {
    public let reference: EpisodeReference
    public let canonRevisionID: UUID
    public let assetDigests: [String]

    public init(reference: EpisodeReference, canonRevisionID: UUID, assetDigests: [String]) {
        self.reference = reference
        self.canonRevisionID = canonRevisionID
        self.assetDigests = assetDigests
    }
}
