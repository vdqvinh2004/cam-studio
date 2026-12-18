import Foundation
import StudioCore
@testable import StudioMedia
import Testing
@testable import CamStudio

@Suite struct SceneCharacterExportTests {
    private static let character = CharacterDefinition(
        name: "mira", base: "host-v1",
        proportions: ["headScale": 1.0, "legLength": 1.0, "shoulderWidth": 1.0],
        palette: ["accent": "#EAA73F", "hair": "#713E2F", "skin": "#F3BD92", "top": "#55437D", "trousers": "#556348"],
        outfit: ["bottom": "trousers", "top": "apron"],
        poses: ["carry", "idle", "point", "sit", "think", "walk"],
        expressions: ["focused", "happy", "neutral", "sad", "surprised"]
    )

    @Test func enAndViExportsCarryApprovedCharactersThroughEveryFrame() async throws {
        try Self.character.validate()
        let brief = ProductBrief(text: ReviewFixture.prompt, productName: ReviewFixture.productName, facts: ReviewFixture.facts)
        let planned = ReviewFixture.plan(for: brief, episodeID: UUID(), canonRevisionID: UUID())
        let scene = SceneV1(style: .review, nodes: [
            .init(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#101010"),
            .init(id: "hero", kind: .character, x: 0.26, y: 0.16, size: 0.48,
                  ref: Self.character.name, pose: "point", expression: "happy"),
            .init(id: "price", kind: .text, x: 0.5, y: 0.85, slot: .label("price"),
                  size: 0.06, color: "#FFFFFF", align: .center, weight: .bold),
        ])
        let characterVisual = ShotVisual(template: .scene, palette: .neutral, layers: [.scene(scene)])
        var shots = planned.shots
        shots[0] = Shot(id: shots[0].id, range: .init(start: 0, end: 2), visual: characterVisual)
        shots[1] = Shot(id: shots[1].id, range: .init(start: 2, end: 450), visual: shots[1].visual)
        shots[2] = Shot(id: shots[2].id, range: .init(start: 450, end: 900), visual: shots[2].visual)
        let withScene = Episode(id: planned.id, brief: planned.brief, canonRevisionID: planned.canonRevisionID,
                                shots: shots, editions: planned.editions)
        #expect(throws: CutPlanError.invalidVisual) {
            try withScene.validatePlan(expectedBrief: brief, assets: [])
        }
        let completed = try ReviewFixture.completed(from: withScene)
        let assets = try completed.assets.map { asset in
            try MediaAdmission.admit(asset, bytes: try #require(completed.media[asset.digest]))
        }
        let characters = [Self.character.name: Self.character]
        try completed.episode.validatePlan(expectedBrief: brief, approvedFacts: ReviewFixture.facts,
                                           assets: completed.assets, characters: characters)

        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        var digests: [EditionLanguage: String] = [:]
        for language in [EditionLanguage.en, .vi] {
            let result = try await ReviewExport.export(completed.episode, language: language, assets: assets,
                                                       approvedFacts: ReviewFixture.facts, to: root,
                                                       folderName: "Character-\(language.rawValue)",
                                                       mode: .photoAndNative, characters: characters,
                                                       frameCount: ExportFixtureSupport.shortFrameCount)
            #expect(result.frameCount == ExportFixtureSupport.shortFrameCount)
            digests[language] = Asset.sha256(of: try Data(contentsOf: result.movie))
        }
        #expect(digests[.en] != nil && digests[.en] != digests[.vi])
    }
}
