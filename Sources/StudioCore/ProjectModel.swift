import CryptoKit
import Foundation

public struct Project: Codable, Equatable, Sendable {
    /// Default format for new audio-free packages; audio-bearing packages write `audioFormatVersion`.
    public static let currentFormatVersion = 1
    public static let audioFormatVersion = 2
    public static let supportedFormatVersions = 1...2
    public let formatVersion: Int
    public let id: UUID
    public let headRevisionID: UUID
    public let saveToken: UUID
    public let episodeIDs: [UUID]

    public init(formatVersion: Int = Self.currentFormatVersion, id: UUID, headRevisionID: UUID,
                saveToken: UUID = UUID(), episodeIDs: [UUID]) {
        self.formatVersion = formatVersion
        self.id = id
        self.headRevisionID = headRevisionID
        self.saveToken = saveToken
        self.episodeIDs = episodeIDs
    }
}

public struct Revision: Codable, Equatable, Sendable {
    public let id: UUID
    public let parentID: UUID?
    public let snapshot: RevisionSnapshot

    public init(id: UUID, parentID: UUID?, snapshot: RevisionSnapshot) {
        self.id = id
        self.parentID = parentID
        self.snapshot = snapshot
    }

    private enum CodingKeys: String, CodingKey { case id, parentID, snapshot }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(UUID.self, forKey: .id)
        parentID = try fields.decode(UUID?.self, forKey: .parentID)
        snapshot = try fields.decode(RevisionSnapshot.self, forKey: .snapshot)
    }

    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(id, forKey: .id)
        try fields.encode(parentID, forKey: .parentID)
        try fields.encode(snapshot, forKey: .snapshot)
    }
}

public struct RevisionSnapshot: Codable, Equatable, Sendable {
    public let episodes: [EpisodeReference]
    public let canonRevisionID: UUID
    public let assetDigests: [String]

    public init(episodes: [EpisodeReference], canonRevisionID: UUID, assetDigests: [String] = []) {
        self.episodes = episodes
        self.canonRevisionID = canonRevisionID
        self.assetDigests = assetDigests
    }
}

public struct Asset: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case photo, shotRender, narration, score, music, effect, mix
    }

    public enum Format: String, Codable, Sendable {
        case png, jpeg = "jpg", mp4, wav, aiff, mid
    }

    public enum ExportUse: String, Codable, Sendable {
        case cleared, privatePreview, unknown
    }

    public struct Provenance: Codable, Equatable, Sendable {
        public enum Origin: Codable, Equatable, Sendable {
            case userImport
            case generated(provider: String, revision: String)
            case rendered(engine: String, revision: String)
            case preset(engine: String, modelRevision: String, preset: String)
            case pack(name: String, revision: String)
            case systemVoice

            fileprivate var identityParts: [String] {
                switch self {
                case .userImport, .systemVoice: []
                case let .generated(provider, revision): [provider, revision]
                case let .rendered(engine, revision): [engine, revision]
                case let .preset(engine, modelRevision, preset): [engine, modelRevision, preset]
                case let .pack(name, revision): [name, revision]
                }
            }
        }

        public let origin: Origin
        public let source: String
        public let rights: String
        public let attribution: String?

        public init(origin: Origin, source: String, rights: String, attribution: String? = nil) {
            self.origin = origin
            self.source = source
            self.rights = rights
            self.attribution = attribution
        }
    }

    public let digest: String
    public let kind: Kind
    public let format: Format
    public let provenance: Provenance
    public let exportUse: ExportUse

    public init(digest: String, kind: Kind, format: Format, provenance: Provenance, exportUse: ExportUse) {
        self.digest = digest
        self.kind = kind
        self.format = format
        self.provenance = provenance
        self.exportUse = exportUse
    }

    public var isExportable: Bool {
        exportUse == .cleared && (try? validate()) != nil
    }

    public static func sha256(of bytes: Data) -> String {
        SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    public func relativePath() throws -> String {
        try validate()
        return "assets/sha256/\(digest.prefix(2))/\(digest).\(format.rawValue)"
    }

    /// Call on bounded bytes; media admission must independently verify the actual decoder and limits.
    public func verifyDigest(of bytes: Data) throws {
        try validate()
        guard Self.sha256(of: bytes) == digest else { throw ProjectValidationError.assetDigestMismatch }
    }

    static func isValidDigest(_ digest: String) -> Bool {
        digest.utf8.count == 64 && digest.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// Validates an asset's package metadata, not its bytes or eligibility for a private preview.
    public func validate() throws {
        guard Self.isValidDigest(digest) else { throw ProjectValidationError.invalidAssetDigest }
        guard exportUse != .privatePreview, provenance.origin != .systemVoice else {
            throw ProjectValidationError.privateAsset
        }
        guard ([provenance.source, provenance.rights] + provenance.origin.identityParts).allSatisfy({
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) else { throw ProjectValidationError.invalidAssetProvenance }
        let formats: [Format] = switch kind {
        case .photo: [.png, .jpeg]
        case .shotRender: [.png, .jpeg, .mp4]
        case .narration, .music, .effect, .mix: [.wav, .aiff]
        case .score: [.mid]
        }
        guard formats.contains(format) else { throw ProjectValidationError.invalidAssetFormat }
    }
}

public enum ProjectValidationError: Error, Equatable, Sendable {
    case unsupportedFormat(Int)
    case invalidEpisodeIndex, missingHead, duplicateRevision, invalidRevisionTree
    case duplicateEpisode, missingEpisode, duplicateCanon, missingCanon, duplicateAsset, missingAsset
    case invalidAssetDigest, assetDigestMismatch, privateAsset, invalidAssetProvenance, invalidAssetFormat
    case projectChanged, saveTokenReused, acceptedHistoryChanged
}

/// In-memory index of accepted package records, not a wire format. Decode bounded files first, then validate this
/// graph before admitting a read or publishing a save. Filesystem and media-decoder checks are caller-owned.
public struct PackageGraph: Sendable {
    public let project: Project
    public let revisions: [Revision]
    public let episodes: [EpisodeRecord]
    public let canonRevisionIDs: [UUID]
    public let assets: [Asset]

    public init(project: Project, revisions: [Revision], episodes: [EpisodeRecord], canonRevisionIDs: [UUID], assets: [Asset]) {
        self.project = project
        self.revisions = revisions
        self.episodes = episodes
        self.canonRevisionIDs = canonRevisionIDs
        self.assets = assets
    }

    public static func empty() -> Self {
        let root = UUID(), canon = UUID()
        return Self(project: Project(id: UUID(), headRevisionID: root, episodeIDs: []),
                    revisions: [Revision(id: root, parentID: nil, snapshot: .init(episodes: [], canonRevisionID: canon))],
                    episodes: [], canonRevisionIDs: [canon], assets: [])
    }

    /// Pass the last accepted graph on save to reject history changes. The app separately compares the observed
    /// disk save token under file coordination. Moving the head for undo is not a history change.
    public func validate(extending previous: PackageGraph? = nil, checkingCancellation: Bool = false) throws {
        if checkingCancellation { try Task.checkCancellation() }
        guard Project.supportedFormatVersions.contains(project.formatVersion) else {
            throw ProjectValidationError.unsupportedFormat(project.formatVersion)
        }
        let revisionsByID = try index(revisions, by: \.id, onDuplicate: .duplicateRevision)
        let episodesByReference = try index(episodes, by: \.reference, onDuplicate: .duplicateEpisode)
        let assetsByDigest = try index(assets, by: \.digest, onDuplicate: .duplicateAsset)
        let canon = Set(canonRevisionIDs)
        guard canon.count == canonRevisionIDs.count else { throw ProjectValidationError.duplicateCanon }
        guard let head = revisionsByID[project.headRevisionID] else { throw ProjectValidationError.missingHead }
        guard project.episodeIDs == head.snapshot.episodes.map(\.episodeID) else {
            throw ProjectValidationError.invalidEpisodeIndex
        }
        for asset in assets {
            if checkingCancellation { try Task.checkCancellation() }
            try asset.validate()
        }

        let order = try ancestry(in: revisionsByID)
        var canonAncestry: [UUID: [Range<Int>]] = [:]
        for revision in revisions {
            if checkingCancellation { try Task.checkCancellation() }
            if let interval = order[revision.id] { canonAncestry[revision.snapshot.canonRevisionID, default: []].append(interval) }
        }
        for episode in episodes {
            if checkingCancellation { try Task.checkCancellation() }
            guard let origin = revisionsByID[episode.reference.revisionID],
                  let position = order[origin.id]?.lowerBound,
                  origin.snapshot.episodes.contains(episode.reference) else {
                throw ProjectValidationError.missingEpisode
            }
            guard canon.contains(episode.canonRevisionID),
                  canonAncestry[episode.canonRevisionID]?.contains(where: { $0.contains(position) }) == true
            else { throw ProjectValidationError.missingCanon }
            guard episode.assetDigests.allSatisfy({ assetsByDigest[$0] != nil }) else {
                throw ProjectValidationError.missingAsset
            }
        }
        for revision in revisions {
            if checkingCancellation { try Task.checkCancellation() }
            let snapshot = revision.snapshot
            let episodeIDs = snapshot.episodes.map(\.episodeID)
            let parentIDs = revision.parentID.flatMap { revisionsByID[$0]?.snapshot.episodes.map(\.episodeID) } ?? []
            guard episodeIDs.count <= 2, Set(episodeIDs).count == episodeIDs.count,
                  episodeIDs.starts(with: parentIDs) else { throw ProjectValidationError.invalidEpisodeIndex }
            guard canon.contains(snapshot.canonRevisionID) else { throw ProjectValidationError.missingCanon }
            guard snapshot.assetDigests.allSatisfy({ assetsByDigest[$0] != nil }) else {
                throw ProjectValidationError.missingAsset
            }
            guard let position = order[revision.id]?.lowerBound,
                  snapshot.episodes.allSatisfy({ ref in
                      episodesByReference[ref] != nil && order[ref.revisionID]?.contains(position) == true
                  }) else { throw ProjectValidationError.missingEpisode }
        }
        if let previous {
            if checkingCancellation { try Task.checkCancellation() }
            guard previous.project.id == project.id else { throw ProjectValidationError.projectChanged }
            guard previous.project.saveToken != project.saveToken else { throw ProjectValidationError.saveTokenReused }
            guard previous.revisions.allSatisfy({ revisionsByID[$0.id] == $0 }),
                  previous.episodes.allSatisfy({ episodesByReference[$0.reference] == $0 }),
                  previous.assets.allSatisfy({ assetsByDigest[$0.digest] == $0 }),
                  canon.isSuperset(of: previous.canonRevisionIDs) else { throw ProjectValidationError.acceptedHistoryChanged }
        }
    }

    // Subtree intervals let us check version ancestry without walking parents for every episode reference.
    private func ancestry(in revisionsByID: [UUID: Revision]) throws -> [UUID: Range<Int>] {
        let roots = revisions.filter { $0.parentID == nil }
        guard roots.count == 1, let root = roots.first else { throw ProjectValidationError.invalidRevisionTree }
        var children: [UUID: [UUID]] = [:]
        for revision in revisions {
            if let parent = revision.parentID {
                guard revisionsByID[parent] != nil else { throw ProjectValidationError.invalidRevisionTree }
                children[parent, default: []].append(revision.id)
            }
        }
        var stack: [(id: UUID, entry: Int?)] = [(root.id, nil)]
        var order: [UUID: Range<Int>] = [:]
        var visited = 0
        while let (id, entry) = stack.popLast() {
            if let entry {
                order[id] = entry..<visited
            } else {
                stack.append((id, visited))
                visited += 1
                for child in children[id] ?? [] { stack.append((child, nil)) }
            }
        }
        // A cycle with one parent per revision is disconnected from the single root.
        guard visited == revisions.count else { throw ProjectValidationError.invalidRevisionTree }
        return order
    }
}

private func index<T, Key: Hashable>(_ values: [T], by key: KeyPath<T, Key>, onDuplicate error: ProjectValidationError) throws -> [Key: T] {
    var indexed: [Key: T] = [:]
    for value in values {
        guard indexed.updateValue(value, forKey: value[keyPath: key]) == nil else { throw error }
    }
    return indexed
}
