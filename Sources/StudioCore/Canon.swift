import Foundation

public enum CanonValue: Codable, Equatable, Sendable {
    case productIdentity(name: String)
    case productClaim(key: String, text: LocalizedText)
    case visualReference(assetDigest: String)
    case palette(Palette)
    case narrator(language: EditionLanguage, voice: VoiceBinding)
    case character(CharacterDefinition)

    fileprivate enum Slot: Hashable { case identity, claim(String), visualReference, palette, narrator(EditionLanguage), character(String) }

    fileprivate var slot: Slot {
        switch self {
        case .productIdentity: .identity
        case let .productClaim(key, _): .claim(key)
        case .visualReference: .visualReference
        case .palette: .palette
        case let .narrator(language, _): .narrator(language)
        case let .character(definition): .character(definition.name)
        }
    }

    fileprivate func validate(assets: [String: Asset]) throws {
        switch self {
        case let .productIdentity(name):
            guard validCutText(name, limit: 256) else { throw CanonError.invalidFact }
        case let .productClaim(key, text):
            guard (1...64).contains(key.utf8.count), key.utf8.allSatisfy({
                (97...122).contains($0) || (48...57).contains($0) || $0 == 45
            }), validCutText(text.en), validCutText(text.vi) else { throw CanonError.invalidFact }
        case let .visualReference(digest):
            guard let asset = assets[digest], asset.kind == .photo, asset.isExportable else { throw CanonError.invalidReference }
        case let .narrator(_, voice):
            guard (try? voice.validate(asset: assets[voice.assetDigest])) != nil else { throw CanonError.invalidReference }
        case .palette: break
        case let .character(definition): try definition.validate()
        }
    }
}

public struct CanonFact: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable { case draft, approved, retired }

    public let id: UUID
    public let version: Int
    public let status: Status
    public let value: CanonValue
    public let source: String

    public init(id: UUID, version: Int, status: Status, value: CanonValue, source: String) {
        self.id = id
        self.version = version
        self.status = status
        self.value = value
        self.source = source
    }

    fileprivate func validate(assets: [String: Asset]) throws {
        guard version > 0, validCutText(source) else { throw CanonError.invalidFact }
        try value.validate(assets: assets)
    }
}

public struct CanonProposal: Equatable, Sendable {
    public let baseRevisionID: UUID
    public let facts: [CanonFact]
    public let retiring: Set<UUID>

    public init(baseRevisionID: UUID, facts: [CanonFact], retiring: Set<UUID> = []) {
        self.baseRevisionID = baseRevisionID
        self.facts = facts
        self.retiring = retiring
    }
}

public struct CanonConflict: Equatable, Sendable {
    public let accepted: CanonFact
    public let proposed: CanonFact
}

public struct ApprovedCanon: Equatable, Sendable {
    public fileprivate(set) var productName: String?
    public fileprivate(set) var productFacts: [ProductFact] = []
    public fileprivate(set) var visualReferences: [String] = []
    public fileprivate(set) var palette: Palette?
    public fileprivate(set) var narrators: [EditionLanguage: VoiceBinding] = [:]
    public fileprivate(set) var characters: [String: CharacterDefinition] = [:]
}

public enum CanonError: Error, Equatable, Sendable {
    case invalidFact, invalidProposal, unapprovedFact, invalidReference, staleBase, unconfirmedConflicts
    case invalidEpisodeIndex, continuityMismatch
}

public struct CanonRevision: Codable, Equatable, Sendable {
    public let id: UUID
    public let facts: [CanonFact]

    public init(id: UUID, facts: [CanonFact]) {
        self.id = id
        self.facts = facts
    }

    public func approved(assets: [Asset]) throws -> ApprovedCanon {
        try approved(assets: canonAssetIndex(assets))
    }

    fileprivate func approved(assets: [String: Asset]) throws -> ApprovedCanon {
        var approved = ApprovedCanon()
        var ids: Set<UUID> = [], slots: Set<CanonValue.Slot> = []
        for fact in facts {
            guard fact.status != .draft else { throw CanonError.unapprovedFact }
            try fact.validate(assets: assets)
            guard ids.insert(fact.id).inserted, slots.insert(fact.value.slot).inserted else { throw CanonError.invalidFact }
            guard fact.status == .approved else { continue }
            switch fact.value {
            case let .productIdentity(name): approved.productName = name
            case let .productClaim(_, text): approved.productFacts.append(.init(id: fact.id, text: text))
            case let .visualReference(digest): approved.visualReferences.append(digest)
            case let .palette(palette): approved.palette = palette
            case let .narrator(language, voice): approved.narrators[language] = voice
            case let .character(definition): approved.characters[definition.name] = definition
            }
        }
        return approved
    }

    /// Conflicts are typed slot replacements, not inferences about the meaning of prose in new claims.
    public func review(_ proposal: CanonProposal, assets: [Asset]) throws -> [CanonConflict] {
        try resolve(proposal, assets: assets).conflicts
    }

    /// Call only on affirmative user approval. Draft versions cannot select accepted fact IDs or versions.
    public func approving(_ proposal: CanonProposal, confirming conflictIDs: Set<UUID> = [],
                          assets: [Asset], newRevisionID: UUID = UUID()) throws -> CanonRevision {
        let resolved = try resolve(proposal, assets: assets)
        guard conflictIDs == Set(resolved.conflicts.map(\.accepted.id)) else { throw CanonError.unconfirmedConflicts }
        guard newRevisionID != id, facts != resolved.facts else { throw CanonError.invalidProposal }
        return .init(id: newRevisionID, facts: resolved.facts)
    }

    private func resolve(_ proposal: CanonProposal, assets: [Asset]) throws -> (facts: [CanonFact], conflicts: [CanonConflict]) {
        guard proposal.baseRevisionID == id else { throw CanonError.staleBase }
        let assets = try canonAssetIndex(assets)
        _ = try approved(assets: assets)
        var facts = self.facts, conflicts: [CanonConflict] = []
        let slots = Dictionary(uniqueKeysWithValues: facts.indices.map { (facts[$0].value.slot, $0) })
        let byID = Dictionary(uniqueKeysWithValues: facts.indices.map { (facts[$0].id, $0) })
        var proposedIDs: Set<UUID> = [], proposedSlots: Set<CanonValue.Slot> = []
        for draft in proposal.facts {
            guard draft.status == .draft, proposedIDs.insert(draft.id).inserted,
                  proposedSlots.insert(draft.value.slot).inserted else { throw CanonError.invalidProposal }
            try draft.validate(assets: assets)
            let slot = slots[draft.value.slot]
            if let index = byID[draft.id], index != slot { throw CanonError.invalidProposal }
            if let slot {
                let accepted = facts[slot]
                guard !proposal.retiring.contains(accepted.id), accepted.version < Int.max else { throw CanonError.invalidProposal }
                if accepted.status == .approved {
                    if accepted.value == draft.value && accepted.source == draft.source { continue }
                    conflicts.append(.init(accepted: accepted, proposed: draft))
                }
                facts[slot] = .init(id: accepted.id, version: accepted.version + 1, status: .approved, value: draft.value, source: draft.source)
            } else {
                facts.append(.init(id: draft.id, version: 1, status: .approved, value: draft.value, source: draft.source))
            }
        }
        for id in proposal.retiring {
            guard let index = byID[id] else { throw CanonError.invalidProposal }
            let fact = facts[index]
            guard fact.status == .approved, fact.version < Int.max else { throw CanonError.invalidProposal }
            facts[index] = .init(id: id, version: fact.version + 1, status: .retired, value: fact.value, source: fact.source)
        }
        return (facts, conflicts)
    }

    /// App IO owns snapshot publication and inherits canon files unchanged. This creates a graph with a new episode
    /// reference without retargeting any older episode. Drafts may defer rendering and voice output.
    public func continuing(with episode: Episode, in graph: PackageGraph, revisionID: UUID = UUID()) throws -> PackageGraph {
        try graph.validate()
        guard graph.project.episodeIDs.count == 1, !graph.episodes.contains(where: { $0.reference.episodeID == episode.id })
        else { throw CanonError.invalidEpisodeIndex }
        guard let head = graph.revisions.first(where: { $0.id == graph.project.headRevisionID }),
              head.snapshot.canonRevisionID == id, episode.canonRevisionID == id else { throw CanonError.continuityMismatch }
        let canon = try approved(assets: graph.assets)
        guard canon.productName.map({ $0.utf8.elementsEqual(episode.brief.productName.utf8) }) != false,
              canon.palette.map({ palette in episode.shots.allSatisfy { $0.visual.palette == palette } }) != false
        else { throw CanonError.continuityMismatch }
        // New scene admissions require paired editions; legacy package reads and re-saves stay relaxed.
        try episode.validateDraft(expectedBrief: episode.brief, approvedFacts: canon.productFacts, assets: graph.assets,
                                  characters: canon.characters, requirePairedScriptLines: episode.hasSceneShot)
        let record = episode.record(revisionID: revisionID)
        let photos = Set(episode.shots.flatMap { shot in
            shot.visual.layers.compactMap { layer -> String? in
                if case let .photo(photo) = layer { return photo.assetDigest }
                return nil
            }
        })
        guard episode.shots.isEmpty || Set(canon.visualReferences).isSubset(of: photos) else { throw CanonError.continuityMismatch }
        for edition in episode.editions {
            guard let approved = canon.narrators[edition.language], let voice = edition.voice else { continue }
            if case let .preset(preset, _) = approved, case let .preset(candidate, _) = voice, preset == candidate { continue }
            guard voice == approved else { throw CanonError.continuityMismatch }
        }
        let next = Revision(id: revisionID, parentID: head.id,
                            snapshot: .init(episodes: head.snapshot.episodes + [record.reference], canonRevisionID: id,
                                            assetDigests: Set(head.snapshot.assetDigests + record.assetDigests).sorted()))
        let project = Project(id: graph.project.id, headRevisionID: revisionID, episodeIDs: graph.project.episodeIDs + [episode.id])
        let result = PackageGraph(project: project, revisions: graph.revisions + [next], episodes: graph.episodes + [record],
                                  canonRevisionIDs: graph.canonRevisionIDs, assets: graph.assets)
        try result.validate(extending: graph)
        return result
    }
}

public extension PackageGraph {
    /// Validate typed canon files separately from the graph projection. Compare all old files on save, including undo.
    func validateCanon(_ snapshots: [CanonRevision], extending previous: [CanonRevision] = [],
                       checkingCancellation: Bool = false) throws {
        var byID: [UUID: CanonRevision] = [:]
        let assets = try canonAssetIndex(assets)
        for snapshot in snapshots {
            if checkingCancellation { try Task.checkCancellation() }
            guard byID.updateValue(snapshot, forKey: snapshot.id) == nil else { throw ProjectValidationError.duplicateCanon }
            _ = try snapshot.approved(assets: assets)
        }
        guard Set(byID.keys) == Set(canonRevisionIDs) else { throw ProjectValidationError.missingCanon }
        guard previous.allSatisfy({ byID[$0.id] == $0 }) else { throw ProjectValidationError.acceptedHistoryChanged }
    }
}

private func canonAssetIndex(_ assets: [Asset]) throws -> [String: Asset] {
    var index: [String: Asset] = [:]
    for asset in assets {
        guard index.updateValue(asset, forKey: asset.digest) == nil else { throw ProjectValidationError.duplicateAsset }
    }
    return index
}
