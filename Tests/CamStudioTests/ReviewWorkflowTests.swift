import Foundation
import StudioCore
import StudioProviders
import Testing
@testable import CamStudio

@Suite @MainActor struct ReviewWorkflowTests {
    @Test func savedBriefReopensWithoutPlanningOrOriginalFiles() async throws {
        let document = StudioDocument()
        let undo = UndoManager()
        let workspace = ReviewWorkspace()
        workspace.productName = "Night Light"
        workspace.prompt = "Explain the controls in two languages."
        try workspace.saveBrief(in: document, undoManager: undo)
        let reopened = StudioDocument()
        let saved = try withPackageDirectory { directory in
            let url = directory.appending(path: "Review.camstudio")
            _ = try ProjectPackageIO.save(document.package, to: url, expecting: nil)
            return try ProjectPackageIO.read(from: url)
        }
        let token = saved.graph.project.saveToken
        try await reopened.apply(snapshot: .init(package: saved, publicationToken: token, openedToken: token, documentURL: nil), previous: nil)
        #expect(reopened.activeEpisode?.brief == ProductBrief(text: workspace.prompt, productName: workspace.productName))
        #expect(reopened.activeEpisode?.shots.isEmpty == true)
        #expect(reopened.activeEpisode?.editions.isEmpty == true)
    }

    @Test func offlineVisualsAndPreviewAreExplicitAndNeverSelectAProvider() {
        let workspace = ReviewWorkspace()
        #expect(workspace.visuals == nil)
        #expect(workspace.previewVoice == .cleared)
        workspace.visuals = .photosAndGraphics
        workspace.previewVoice = .privateSystemVoice
        #expect(workspace.visuals == .photosAndGraphics)
        #expect(workspace.exportRequest(in: StudioDocument()) == nil)
    }

    @Test func clearedPhotoSelectionDoesNotReadAnythingBeforeAffirmation() throws {
        let workspace = ReviewWorkspace()
        let fixture = URL(fileURLWithPath: "/unused/photo.png")
        workspace.stagePhotoSelection([fixture])
        #expect(workspace.pendingPhotoCount == 1)
        #expect(workspace.takeClearedPhotoSelection(confirmed: false).isEmpty)
        #expect(workspace.takeClearedPhotoSelection(confirmed: true).isEmpty)
        workspace.stagePhotoSelection([fixture])
        #expect(workspace.takeClearedPhotoSelection(confirmed: true) == [fixture])
        #expect(workspace.takeClearedPhotoSelection(confirmed: true).isEmpty)
    }

    @Test func cancellingPhotoImportRevokesTheCurrentTicket() {
        let workspace = ReviewWorkspace()
        let first = workspace.beginPhotoImport()
        workspace.cancelPhotoImport()
        let next = workspace.beginPhotoImport()
        workspace.finishPhotoImport(first, outcome: .failed)
        #expect(workspace.isImporting)
        workspace.finishPhotoImport(next, outcome: .cancelled)
        #expect(!workspace.isImporting)
        #expect(workspace.photoIssue == nil)
    }

    @Test(arguments: [EditionLanguage.en, .vi])
    func exportTargetsOnlyTheSelectedClearedEdition(language: EditionLanguage) throws {
        let document = StudioDocument()
        let completed = try reviewFixture(in: document.package)
        try document.accept(completed, undoManager: UndoManager())
        let workspace = ReviewWorkspace()
        workspace.language = language
        #expect(workspace.exportRequest(in: document)?.edition.language == language)
        workspace.previewVoice = .privateSystemVoice
        #expect(workspace.exportRequest(in: document) == nil)
    }

    @Test func shippingProviderChoicesDoNotExposeTheTestHarness() {
        #expect(ProviderVendor.allCases.map(\.rawValue) == ["claude", "codex", "opencode", "pi"])
    }
}

func packageWithEpisode(_ episode: Episode, extending package: ProjectPackage, assets: [Asset] = [],
                        media: [String: Data] = [:]) throws -> ProjectPackage {
    let graph = package.graph
    let base = try #require(graph.revisions.first { $0.id == graph.project.headRevisionID })
    let id = UUID()
    let record = episode.record(revisionID: id)
    var references = base.snapshot.episodes
    if let index = references.firstIndex(where: { $0.episodeID == episode.id }) { references[index] = record.reference }
    else { references.append(record.reference) }
    let revision = Revision(id: id, parentID: base.id,
                            snapshot: .init(episodes: references, canonRevisionID: base.snapshot.canonRevisionID,
                                            assetDigests: record.assetDigests))
    var payloads = package.episodes
    payloads[record.reference] = episode
    return ProjectPackage(graph: .init(project: Project(id: graph.project.id, headRevisionID: id,
                                                         episodeIDs: references.map(\.episodeID)),
                                       revisions: graph.revisions + [revision], episodes: graph.episodes + [record],
                                       canonRevisionIDs: graph.canonRevisionIDs, assets: graph.assets + assets.filter { new in !graph.assets.contains { $0.digest == new.digest } }),
                          media: package.media.merging(media) { old, _ in old }, episodes: payloads, canon: package.canon)
}

func reviewFixture(in package: ProjectPackage) throws -> ProjectPackage {
    let canon = try #require(package.graph.canonRevisionIDs.first)
    let name = "Đèn Mini"
    var assets: [Asset] = []
    var media: [String: Data] = [:]
    let editions = [EditionLanguage.en, .vi].map { language in
        let line = ScriptLine(id: UUID(), text: name)
        func fixtureAsset(_ kind: Asset.Kind) -> String {
            let data = fixtureWAV(sample: (language == .en ? 1 : 2) + (kind == .mix ? 2 : 0))
            let digest = Asset.sha256(of: data)
            assets.append(Asset(digest: digest, kind: kind, format: .wav,
                                provenance: .init(origin: .userImport, source: "Test", rights: "Original"), exportUse: .cleared))
            media[digest] = data
            return digest
        }
        return CutEdition(language: language, script: [line], voice: .recording(assetDigest: fixtureAsset(.narration)),
                          captions: [CaptionCue(lineID: line.id, text: name, range: .init(start: 0, end: 48_000))],
                          mixAssetDigest: fixtureAsset(.mix))
    }
    let shots = (0..<3).map { index in
        Shot(id: UUID(), range: .init(start: index * 300, end: (index + 1) * 300),
             visual: .init(template: .productCard, palette: .neutral, layers: [.productName]))
    }
    return try packageWithEpisode(Episode(id: UUID(), brief: .init(text: "Review the lamp", productName: name),
                                          canonRevisionID: canon, shots: shots, editions: editions),
                                  extending: package, assets: assets, media: media)
}

private func fixtureWAV(sample: UInt8) -> Data {
    let byteCount: UInt32 = 96_000
    var wav = Data()
    func tag(_ text: String) { wav.append(contentsOf: text.utf8) }
    func number<T: FixedWidthInteger>(_ value: T) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { wav.append(contentsOf: $0) }
    }
    tag("RIFF"); number(byteCount + 36); tag("WAVE")
    tag("fmt "); number(UInt32(16)); number(UInt16(1)); number(UInt16(1)); number(UInt32(48_000))
    number(byteCount); number(UInt16(2)); number(UInt16(16))
    tag("data"); number(byteCount)
    wav.append(Data(repeating: sample, count: Int(byteCount)))
    return wav
}
