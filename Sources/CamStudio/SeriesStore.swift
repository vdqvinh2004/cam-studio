import Foundation
import StudioCore

@MainActor enum SeriesStore {
    struct Review {
        let proposal: CanonProposal
        let conflicts: [CanonConflict]
        fileprivate let epoch: UUID
    }

    static func currentCanon(in document: StudioDocument) -> CanonRevision? {
        document.package.canon.first { $0.id == document.head?.snapshot.canonRevisionID }
    }

    static func pinnedCanon(in document: StudioDocument, for episode: Episode) throws -> ApprovedCanon? {
        try document.package.canon.first { $0.id == episode.canonRevisionID }?.approved(assets: document.package.graph.assets)
    }

    static func review(_ proposal: CanonProposal, in document: StudioDocument) throws -> Review {
        guard let base = currentCanon(in: document) else { throw CanonError.staleBase }
        return Review(proposal: proposal, conflicts: try base.review(proposal, assets: document.package.graph.assets),
                      epoch: document.editEpoch)
    }

    static func reviewActiveEpisode(in document: StudioDocument) throws -> Review {
        guard let base = currentCanon(in: document), let episode = document.activeEpisode else { throw CanonError.invalidProposal }
        var values: [CanonValue] = [.productIdentity(name: episode.brief.productName)]
        values += episode.brief.facts.map { .productClaim(key: $0.id.uuidString.lowercased(), text: $0.text) }
        if let first = episode.shots.first { values.append(.palette(first.visual.palette)) }
        if let reference = episode.shots.lazy.flatMap(\.visual.layers).compactMap({ layer -> String? in
            guard case let .photo(photo) = layer, !photo.illustrative else { return nil }
            return photo.assetDigest
        }).first {
            values.append(.visualReference(assetDigest: reference))
        }
        values += episode.editions.compactMap { edition in
            edition.voice.map { .narrator(language: edition.language, voice: $0) }
        }
        let proposal = CanonProposal(baseRevisionID: base.id, facts: values.map {
            CanonFact(id: UUID(), version: 1, status: .draft, value: $0, source: episode.id.uuidString.lowercased())
        })
        return try review(proposal, in: document)
    }

    static func approve(_ review: Review, confirming conflicts: Set<UUID>, in document: StudioDocument,
                        undoManager: UndoManager) throws {
        guard review.epoch == document.editEpoch, let head = document.head, let base = currentCanon(in: document) else {
            throw CanonError.staleBase
        }
        let package = document.package
        let canon = try base.approving(review.proposal, confirming: conflicts, assets: package.graph.assets)
        let approved = try canon.approved(assets: package.graph.assets)
        let retained = head.snapshot.assetDigests + approved.visualReferences + approved.narrators.values.map(\.assetDigest)
        let revision = Revision(id: UUID(), parentID: head.id,
                                snapshot: .init(episodes: head.snapshot.episodes, canonRevisionID: canon.id,
                                                assetDigests: Set(retained).sorted()))
        let project = Project(id: package.graph.project.id, headRevisionID: revision.id, episodeIDs: package.graph.project.episodeIDs)
        let graph = PackageGraph(project: project, revisions: package.graph.revisions + [revision], episodes: package.graph.episodes,
                                 canonRevisionIDs: package.graph.canonRevisionIDs + [canon.id], assets: package.graph.assets)
        try document.accept(ProjectPackage(graph: graph, media: package.media, episodes: package.episodes,
                                           canon: package.canon + [canon]), undoManager: undoManager)
    }

    static func startEpisodeTwo(brief: String, in document: StudioDocument, undoManager: UndoManager) throws {
        guard let canon = currentCanon(in: document) else { throw CanonError.continuityMismatch }
        let approved = try canon.approved(assets: document.package.graph.assets)
        guard let name = approved.productName else { throw CanonError.continuityMismatch }
        let episode = Episode(id: UUID(), brief: .init(text: brief.trimmingCharacters(in: .whitespacesAndNewlines), productName: name),
                              canonRevisionID: canon.id)
        try startEpisodeTwo(episode, in: document, undoManager: undoManager)
    }

    static func startEpisodeTwo(_ episode: Episode, in document: StudioDocument, undoManager: UndoManager) throws {
        guard let canon = currentCanon(in: document),
              try canon.approved(assets: document.package.graph.assets).productName != nil else {
            throw CanonError.continuityMismatch
        }
        let package = document.package
        let revisionID = UUID()
        let graph = try canon.continuing(with: episode, in: package.graph, revisionID: revisionID)
        var episodes = package.episodes
        episodes[EpisodeReference(episodeID: episode.id, revisionID: revisionID)] = episode
        try document.accept(ProjectPackage(graph: graph, media: package.media, episodes: episodes, canon: package.canon),
                            undoManager: undoManager)
        document.selectEpisode(episode.id)
    }
}
