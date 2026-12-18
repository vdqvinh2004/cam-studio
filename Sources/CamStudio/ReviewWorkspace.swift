import Foundation
import StudioCore
import StudioMedia
import StudioProviders

@MainActor @Observable final class ReviewWorkspace {
    enum Visuals: Hashable { case photosAndGraphics, codex }
    enum PreviewVoice: Hashable { case cleared, privateSystemVoice }
    enum PhotoOutcome { case admitted([MediaAdmission.Admitted]), failed, cancelled }
    enum Issue: Error { case invalidBrief, acceptedCut, importFailed }

    var productName = ""
    var prompt = ""
    var language: EditionLanguage = .en
    var visuals: Visuals?
    var previewVoice: PreviewVoice = .cleared
    var sceneStyle: StyleRelease.Style = .review
    var sceneShotID: UUID?
    private var pendingPhotos: [URL] = []
    private var photoTicket: UUID?
    @ObservationIgnored private var importTask: Task<Void, Never>?
    private(set) var imported: [MediaAdmission.Admitted] = []
    private(set) var photoIssue: Issue?
    var pendingPhotoCount: Int { pendingPhotos.count }
    var isImporting: Bool { photoTicket != nil }

    func loadBrief(from document: StudioDocument) {
        productName = document.activeEpisode?.brief.productName ?? ""
        prompt = document.activeEpisode?.brief.text ?? ""
    }

    func resetPhotoSelection() {
        cancelPhotoImport()
        imported = []
        pendingPhotos = []
        photoIssue = nil
    }

    func stagePhotoSelection(_ urls: [URL]) { pendingPhotos = urls }

    func takeClearedPhotoSelection(confirmed: Bool) -> [URL] {
        defer { pendingPhotos = [] }
        return confirmed ? pendingPhotos : []
    }

    func beginPhotoImport() -> UUID {
        let ticket = UUID()
        photoTicket = ticket
        photoIssue = nil
        return ticket
    }

    func cancelPhotoImport() {
        photoTicket = nil
        importTask?.cancel()
        importTask = nil
    }

    func importClearedPhotos() {
        let urls = takeClearedPhotoSelection(confirmed: true)
        guard !urls.isEmpty, !isImporting else { return }
        let previousCount = imported.count
        let previousBytes = imported.reduce(0) { $0 + $1.bytes.count }
        let ticket = beginPhotoImport()
        importTask = Task { [weak self] in
            do {
                let photos = try await Self.admitPhotos(urls, previousCount: previousCount, previousBytes: previousBytes)
                try Task.checkCancellation()
                self?.finishPhotoImport(ticket, outcome: .admitted(photos))
            } catch is CancellationError {
                self?.finishPhotoImport(ticket, outcome: .cancelled)
            } catch {
                self?.finishPhotoImport(ticket, outcome: .failed)
            }
        }
    }

    func finishPhotoImport(_ ticket: UUID, outcome: PhotoOutcome) {
        guard photoTicket == ticket else { return }
        photoTicket = nil
        importTask = nil
        switch outcome {
        case .admitted(let batch):
            for item in batch where !imported.contains(where: { $0.asset.digest == item.asset.digest }) { imported.append(item) }
        case .failed: photoIssue = .importFailed
        case .cancelled: break
        }
    }

    @concurrent static func admitPhotos(_ selections: [URL], previousCount: Int, previousBytes: Int) async throws -> [MediaAdmission.Admitted] {
        guard selections.count <= 8 - previousCount else { throw Issue.importFailed }
        var remaining = 128 * 1024 * 1024 - previousBytes
        return try selections.map { url in
            try Task.checkCancellation()
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            let imported = try MediaAdmission.importFile(url, kind: .photo,
                                                         provenance: .init(origin: .userImport, source: "Local photo", rights: "User confirmed permission for use in this review"),
                                                         exportUse: .cleared, byteLimit: remaining)
            remaining -= imported.bytes.count
            return imported
        }
    }

    func saveBrief(in document: StudioDocument, undoManager: UndoManager) throws {
        let package = document.package
        guard let base = document.head else { throw ProjectValidationError.missingHead }
        let existing = document.activeEpisode
        guard existing?.shots.isEmpty != false, existing?.editions.isEmpty != false else { throw Issue.acceptedCut }
        let brief = ProductBrief(text: prompt.trimmingCharacters(in: .whitespacesAndNewlines),
                                 productName: productName.trimmingCharacters(in: .whitespacesAndNewlines),
                                 facts: existing?.brief.facts ?? [])
        let episode = Episode(id: existing?.id ?? UUID(), brief: brief,
                              canonRevisionID: existing?.canonRevisionID ?? base.snapshot.canonRevisionID)
        let additions = imported.filter { package.media[$0.asset.digest] == nil }
        let assets = package.graph.assets + additions.map(\.asset)
        let canon = try SeriesStore.pinnedCanon(in: document, for: episode)
        if let name = canon?.productName, !name.utf8.elementsEqual(brief.productName.utf8) { throw Issue.invalidBrief }
        do {
            try episode.validateDraft(expectedBrief: brief, approvedFacts: canon?.productFacts ?? [], assets: assets,
                                      characters: canon?.characters ?? [:])
        } catch { throw Issue.invalidBrief }
        let selectedDigests = Set(base.snapshot.assetDigests + imported.map(\.asset.digest)).sorted()
        guard existing?.brief != brief || selectedDigests != base.snapshot.assetDigests else { return }
        let accepted = UUID()
        let record = episode.record(revisionID: accepted)
        var refs = base.snapshot.episodes
        if let index = refs.firstIndex(where: { $0.episodeID == episode.id }) { refs[index] = record.reference }
        else { refs.append(record.reference) }
        let revision = Revision(id: accepted, parentID: base.id,
                                snapshot: .init(episodes: refs, canonRevisionID: base.snapshot.canonRevisionID,
                                                assetDigests: selectedDigests))
        let project = Project(id: package.graph.project.id, headRevisionID: accepted, episodeIDs: refs.map(\.episodeID))
        let graph = PackageGraph(project: project, revisions: package.graph.revisions + [revision],
                                 episodes: package.graph.episodes + [record], canonRevisionIDs: package.graph.canonRevisionIDs, assets: assets)
        var media = package.media
        for item in additions { media[item.asset.digest] = item.bytes }
        var episodes = package.episodes
        episodes[record.reference] = episode
        try document.accept(ProjectPackage(graph: graph, media: media, episodes: episodes, canon: package.canon), undoManager: undoManager)
        imported = []
    }

    func exportRequest(in document: StudioDocument) -> (episode: Episode, edition: CutEdition)? {
        guard previewVoice == .cleared, let episode = document.activeEpisode, !episode.shots.isEmpty,
              episode.shots.allSatisfy({ document.sceneShotIssues[$0.id] == nil }),
              let edition = episode.edition(language), let voice = edition.voice, let mix = edition.mixAssetDigest,
              !edition.captions.isEmpty else { return nil }
        let assets = document.package.graph.assets
        guard assets.contains(where: { $0.digest == voice.assetDigest && $0.kind == .narration && $0.isExportable }),
              assets.contains(where: { $0.digest == mix && $0.kind == .mix && $0.isExportable }),
              document.package.media[voice.assetDigest] != nil, document.package.media[mix] != nil else { return nil }
        return (episode, edition)
    }

    /// Records the target shot and prepares the approval request without creating a second batch owner.
    func prepareSceneApproval(shotID: UUID, via route: ProviderRoute, identity: ProviderCLIIdentity,
                              style: StyleRelease.Style, in document: StudioDocument) throws -> ReviewSession.SceneApprovalPreparation {
        let preparation = try ReviewSession.prepareSceneApproval(shotID: shotID, via: route, style: style,
                                                                 identity: identity, language: language, in: document)
        sceneShotID = shotID
        sceneStyle = style
        return preparation
    }

    /// Prepares a scene proposal for the selected shot through the shared review session. Nothing is sent or
    /// committed until the approval sheet confirms and the rendered candidate is accepted.
    func prepareScene(shotID: UUID, via route: ProviderRoute, identity: ProviderCLIIdentity,
                      style: StyleRelease.Style, in document: StudioDocument,
                      session: ReviewSession) throws -> ReviewSession.SceneProposal {
        let proposal = try session.prepareScene(shotID: shotID, via: route, style: style,
                                                identity: identity, language: language, in: document)
        sceneShotID = shotID
        sceneStyle = style
        return proposal
    }
}
