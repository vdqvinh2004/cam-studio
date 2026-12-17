import Foundation

public enum EditOperation: Codable, Equatable, Sendable {
    case gradeScene(shotID: UUID, grade: ShotGrade)
    case changeNarrator(language: EditionLanguage, voice: VoiceBinding)
}

/// Untrusted proposal. A scope is always resolved locally against the accepted cut.
public struct EditIntent: Codable, Equatable, Sendable {
    public let baseRevisionID: UUID
    public let episodeID: UUID
    public let operation: EditOperation

    public init(baseRevisionID: UUID, episodeID: UUID, operation: EditOperation) {
        self.baseRevisionID = baseRevisionID
        self.episodeID = episodeID
        self.operation = operation
    }
}

public enum ArtifactID: Codable, Hashable, Sendable {
    case photo(digest: String)
    case shotRender(shotID: UUID)
    case narration(language: EditionLanguage)
    case captions(language: EditionLanguage)
    case score, music
    case effect(digest: String)
    case mix(language: EditionLanguage)
    case visualPreview
    case preview(language: EditionLanguage)
    case export(language: EditionLanguage)
}

public struct EditScope: Equatable, Sendable {
    public let targetIDs: Set<ArtifactID>
    public let dependentIDs: Set<ArtifactID>
    public let preservedIDs: Set<ArtifactID>

    public var affectedIDs: Set<ArtifactID> { targetIDs.union(dependentIDs) }

    init(targetIDs: Set<ArtifactID>, dependentIDs: Set<ArtifactID>, preservedIDs: Set<ArtifactID>) {
        self.targetIDs = targetIDs
        self.dependentIDs = dependentIDs
        self.preservedIDs = preservedIDs
    }
}
