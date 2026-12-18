import Foundation
import StudioCore
@testable import StudioMedia
import Testing
@testable import CamStudio

private actor CharacterCapture {
    private(set) var received: [EditionLanguage: [String: CharacterDefinition]] = [:]

    func record(_ characters: [String: CharacterDefinition], language: EditionLanguage) {
        received[language] = characters
    }
}

@Suite @MainActor struct SceneCharacterExportTests {
    private static let character = CharacterDefinition(
        name: "mira", base: "host-v1",
        proportions: ["headScale": 1.0, "legLength": 1.0, "shoulderWidth": 1.0],
        palette: ["accent": "#EAA73F", "hair": "#713E2F", "skin": "#F3BD92", "top": "#55437D", "trousers": "#556348"],
        outfit: ["bottom": "trousers", "top": "apron"],
        poses: ["carry", "idle", "point", "sit", "think", "walk"],
        expressions: ["focused", "happy", "neutral", "sad", "surprised"]
    )

    private static func pinnedDocument() throws -> (document: StudioDocument, episode: Episode, brief: ProductBrief) {
        try character.validate()
        let brief = ProductBrief(text: ReviewFixture.prompt, productName: ReviewFixture.productName, facts: ReviewFixture.facts)
        let empty = PackageGraph.empty()
        let canonID = UUID()
        let canon = CanonRevision(id: canonID, facts: [
            CanonFact(id: UUID(), version: 1, status: .approved, value: .character(character),
                      source: "Original character proposal"),
        ])
        let root = Revision(id: empty.project.headRevisionID, parentID: nil,
                            snapshot: .init(episodes: [], canonRevisionID: canonID))
        let base = ProjectPackage(graph: .init(project: empty.project, revisions: [root], episodes: [],
                                               canonRevisionIDs: [canonID], assets: []),
                                  media: [:], canon: [canon])
        let planned = ReviewFixture.plan(for: brief, episodeID: UUID(), canonRevisionID: canonID)
        let scene = SceneV1(style: .review, nodes: [
            .init(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#101010"),
            .init(id: "hero", kind: .character, x: 0.26, y: 0.16, size: 0.48,
                  ref: character.name, pose: "point", expression: "happy"),
            .init(id: "price", kind: .text, x: 0.5, y: 0.85, slot: .label("price"),
                  size: 0.06, color: "#FFFFFF", align: .center, weight: .bold),
        ])
        let characterVisual = ShotVisual(template: .scene, palette: .neutral, layers: [.scene(scene)])
        var shots = planned.shots
        shots[0] = Shot(id: shots[0].id, range: .init(start: 0, end: 2), visual: characterVisual,
                        sceneValidation: .init())
        shots[1] = Shot(id: shots[1].id, range: .init(start: 2, end: 450), visual: shots[1].visual)
        shots[2] = Shot(id: shots[2].id, range: .init(start: 450, end: 900), visual: shots[2].visual)
        let withScene = Episode(id: planned.id, brief: planned.brief, canonRevisionID: planned.canonRevisionID,
                                shots: shots, editions: planned.editions)
        let completed = try ReviewFixture.completed(from: withScene)
        let package = try packageWithEpisode(completed.episode, extending: base,
                                             assets: completed.assets, media: completed.media)
        try package.validate()
        return (StudioDocument(package: package), completed.episode, brief)
    }

    @Test func enAndViExportsCarryApprovedCharactersThroughEveryFrame() async throws {
        let (document, episode, brief) = try Self.pinnedDocument()
        #expect(throws: CutPlanError.invalidVisual) {
            try episode.validatePlan(expectedBrief: brief, assets: [])
        }
        let workspace = ReviewWorkspace()
        let capture = CharacterCapture()
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let exporter = ReviewExportController(exportOperation: { episode, language, assets, facts, parent, folderName, mode, characters, progress in
            await capture.record(characters, language: language)
            return try await ReviewExport.export(episode, language: language, assets: assets, approvedFacts: facts,
                                                 to: parent, folderName: folderName, mode: mode,
                                                 characters: characters,
                                                 frameCount: ExportFixtureSupport.shortFrameCount, progress: progress)
        })
        var digests: [EditionLanguage: String] = [:]
        for language in [EditionLanguage.en, .vi] {
            workspace.language = language
            guard case .ready(let request) = exporter.readiness(in: document, workspace: workspace) else {
                return #expect(Bool(false), "expected ready \(language.rawValue) for pinned character scene")
            }
            #expect(request.episode == episode && request.language == language)
            let task = try #require(exporter.export(in: document, workspace: workspace, to: root))
            await task.value
            guard case .finished(let folder, let movie, _, let frames) = exporter.exportStatus else {
                return #expect(Bool(false), "expected finished \(language.rawValue), got \(exporter.exportStatus)")
            }
            #expect(folder.lastPathComponent == "Review-\(language.rawValue)")
            #expect(movie.lastPathComponent == "review-\(language.rawValue).mp4")
            #expect(frames == ExportFixtureSupport.shortFrameCount)
            digests[language] = Asset.sha256(of: try Data(contentsOf: movie))
        }
        #expect(digests[.en] != nil && digests[.en] != digests[.vi])
        let received = await capture.received
        #expect(received[.en]?[Self.character.name] == Self.character)
        #expect(received[.vi]?[Self.character.name] == Self.character)
    }

    @Test func confirmedSceneEditCarriesPinnedCharacters() async throws {
        let (document, episode, _) = try Self.pinnedDocument()
        let session = ReviewSession()
        let undo = UndoManager()
        let proposal = try session.prepareEdit(.gradeScene(shotID: episode.shots[0].id, grade: .brighter), in: document)
        let task = try #require(session.confirmEdit(proposal, in: document, undo: undo, activity: StudioActivity()))
        await task.value
        #expect(session.editStatus == .accepted)
        let edited = try #require(document.activeEpisode)
        #expect(edited.shots[0].visual.grade == .brighter)
        #expect(edited.shots[0].renderAssetDigest != nil)
        #expect(edited.shots[1] == episode.shots[1] && edited.shots[2] == episode.shots[2])
    }
}
