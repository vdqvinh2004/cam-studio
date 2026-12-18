import Foundation
import StudioCore
import Testing

// T010 (002-scene-dsl). Enabled with T017 after T012/T014 add SceneV1, SceneValidator and the scene
// template/layer/camera hooks in CutPlan.swift.

private struct SceneShotFixture {
    let episodeID = UUID()
    let canonID = UUID()
    let shotIDs = [UUID(), UUID(), UUID()]
    let lineID = UUID()
    let factID = UUID()
    let photoDigest = Asset.sha256(of: Data("scene-shot fixture photo".utf8))
    let renderDigest = Asset.sha256(of: Data("scene-shot fixture accepted render".utf8))

    var fact: ProductFact {
        .init(id: factID, text: .init(en: "It holds 500 mL.", vi: "Bình chứa được 500 mL."))
    }

    var brief: ProductBrief {
        .init(text: "Review the Cam Flask.", productName: "Cam Flask", facts: [fact])
    }

    var photo: Asset {
        .init(digest: photoDigest, kind: .photo, format: .png,
              provenance: .init(origin: .userImport, source: "Fixture", rights: "Cleared"), exportUse: .cleared)
    }

    var renderAsset: Asset {
        .init(digest: renderDigest, kind: .shotRender, format: .mp4,
              provenance: .init(origin: .rendered(engine: "SceneRenderer", revision: "1"),
                                source: "Fixture render", rights: "Owned"), exportUse: .cleared)
    }

    var assets: [Asset] { [photo, renderAsset] }

    var productVisual: ShotVisual {
        .init(template: .productCard, palette: .neutral, layers: [.productName])
    }

    var photoVisual: ShotVisual {
        .init(template: .photoMotion, palette: .neutral,
              layers: [.photo(.init(assetDigest: photoDigest, illustrative: false))])
    }

    static func textNode(id: String, slot: [String: Any], y: Double = 0.2) -> [String: Any] {
        ["id": id, "kind": "text", "slot": slot, "x": 0.5, "y": y, "size": 0.08,
         "color": "p1", "align": "center", "weight": "bold"]
    }

    static func defaultSlots(lineID: UUID, factID: UUID) -> [[String: Any]] {
        [
            textNode(id: "product", slot: ["slot": "productName"], y: 0.2),
            textNode(id: "line", slot: ["slot": "line", "id": lineID.uuidString], y: 0.4),
            textNode(id: "fact", slot: ["slot": "fact", "id": factID.uuidString], y: 0.6),
            textNode(id: "price", slot: ["slot": "label", "name": "price"], y: 0.8),
        ]
    }

    static var camera: [[String: Any]] {
        [
            ["t": 0.0, "scale": 1.0, "x": 0.0, "y": 0.0, "ease": "linear"],
            ["t": 0.5, "scale": 1.2, "x": 0.1, "y": -0.1, "ease": "inOut"],
            ["t": 1.0, "scale": 1.05, "x": 0.02, "y": -0.02, "ease": "out"],
        ]
    }

    static func sceneData(slots: [[String: Any]], camera: [[String: Any]] = SceneShotFixture.camera,
                          ordering: JSONSerialization.WritingOptions = []) throws -> Data {
        let object: [String: Any] = [
            "version": 1,
            "style": "review",
            "palette": ["#0B0D14", "#F2F2F5"],
            "nodes": slots,
            "camera": camera,
        ]
        return try JSONSerialization.data(withJSONObject: object, options: ordering)
    }

    func scene(slots: [[String: Any]]? = nil,
               camera: [[String: Any]] = SceneShotFixture.camera,
               ordering: JSONSerialization.WritingOptions = []) throws -> SceneV1 {
        let data = try SceneShotFixture.sceneData(
            slots: slots ?? SceneShotFixture.defaultSlots(lineID: lineID, factID: factID),
            camera: camera, ordering: ordering)
        return try SceneV1.decode(data)
    }

    func sceneVisual(_ scene: SceneV1, frameCount: Int = 300) -> ShotVisual {
        .init(template: .scene, palette: .neutral, layers: [.scene(scene)],
              keyframes: scene.cameraKeyframes(frameCount: frameCount))
    }

    func episode(visuals: [ShotVisual], renderDigests: [String?] = [nil, nil, nil],
                 viLineID: UUID? = nil) -> Episode {
        let ranges = [FrameRange(start: 0, end: 300), FrameRange(start: 300, end: 600), FrameRange(start: 600, end: 900)]
        let shots = zip(zip(shotIDs, ranges), zip(visuals, renderDigests)).map { ids, visualAndDigest in
            Shot(id: ids.0, range: ids.1, visual: visualAndDigest.0, renderAssetDigest: visualAndDigest.1)
        }
        return .init(
            id: episodeID, brief: brief, canonRevisionID: canonID, shots: shots,
            editions: [
                .init(language: .en, script: [.init(id: lineID, text: fact.text.en, factID: factID)]),
                .init(language: .vi, script: [.init(id: viLineID ?? lineID, text: fact.text.vi, factID: factID)]),
            ])
    }
}

@Suite("Scene shot plan (T010)")
struct SceneShotPlanTests {
    @Test("scene template has exactly one scene layer and existing templates stay unchanged")
    func sceneTemplateRequiresOneSceneLayer() throws {
        let fixture = SceneShotFixture()
        let scene = try fixture.scene()
        let sceneVisual = fixture.sceneVisual(scene)

        #expect(ShotVisual.Template.scene.rawValue == "scene")
        #expect(ShotVisual.Template.photoMotion.rawValue == "photoMotion")
        #expect(ShotVisual.Template.productCard.rawValue == "productCard")
        #expect(sceneVisual.template == .scene)
        #expect(sceneVisual.layers == [.scene(scene)])

        // Existing templates keep their current validation rules and payloads.
        let valid = fixture.episode(visuals: [sceneVisual, fixture.productVisual, fixture.photoVisual])
        try valid.validatePlan(expectedBrief: fixture.brief, assets: fixture.assets)
        #expect(valid.shots[0].renderAssetDigest == nil)

        let photoLayer = ShotLayer.photo(.init(assetDigest: fixture.photoDigest, illustrative: false))
        let invalidVisuals = [
            ShotVisual(template: .scene, palette: .neutral, layers: []),
            ShotVisual(template: .scene, palette: .neutral, layers: [.scene(scene), .scene(scene)]),
            ShotVisual(template: .scene, palette: .neutral, layers: [.scene(scene), .productName]),
            ShotVisual(template: .productCard, palette: .neutral, layers: [.productName, .scene(scene)]),
            ShotVisual(template: .photoMotion, palette: .neutral, layers: [photoLayer, .scene(scene)]),
        ]
        for invalid in invalidVisuals {
            let episode = fixture.episode(visuals: [fixture.productVisual, invalid, fixture.productVisual])
            #expect(throws: CutPlanError.invalidVisual) {
                try episode.validatePlan(expectedBrief: fixture.brief, assets: fixture.assets)
            }
        }
    }

    @Test("scene render digest is absent until accepted and then requires a cleared render asset")
    func sceneRenderDigest() throws {
        let fixture = SceneShotFixture()
        let sceneVisual = fixture.sceneVisual(try fixture.scene())

        let unaccepted = fixture.episode(visuals: [sceneVisual, fixture.productVisual, fixture.productVisual])
        #expect(unaccepted.shots[0].renderAssetDigest == nil)
        try unaccepted.validatePlan(expectedBrief: fixture.brief, assets: fixture.assets)

        let accepted = fixture.episode(visuals: [sceneVisual, fixture.productVisual, fixture.productVisual],
                                       renderDigests: [fixture.renderDigest, nil, nil])
        #expect(accepted.shots[0].renderAssetDigest == fixture.renderDigest)
        try accepted.validatePlan(expectedBrief: fixture.brief, assets: fixture.assets)

        let unknown = fixture.episode(visuals: [sceneVisual, fixture.productVisual, fixture.productVisual],
                                      renderDigests: [Asset.sha256(of: Data("missing render".utf8)), nil, nil])
        #expect(throws: CutPlanError.invalidVisual) {
            try unknown.validatePlan(expectedBrief: fixture.brief, assets: fixture.assets)
        }

        let wrongKind = Asset(digest: fixture.renderDigest, kind: .photo, format: .png,
                              provenance: fixture.renderAsset.provenance, exportUse: .cleared)
        #expect(throws: CutPlanError.invalidVisual) {
            try accepted.validatePlan(expectedBrief: fixture.brief, assets: [fixture.photo, wrongKind])
        }

        let uncleared = Asset(digest: fixture.renderDigest, kind: .shotRender, format: .mp4,
                              provenance: fixture.renderAsset.provenance, exportUse: .unknown)
        #expect(throws: CutPlanError.invalidVisual) {
            try accepted.validatePlan(expectedBrief: fixture.brief, assets: [fixture.photo, uncleared])
        }
    }

    @Test("scene text slots resolve only explicit cross-edition line IDs")
    func sceneTextSlotsResolveAgainstEpisode() throws {
        let fixture = SceneShotFixture()
        let sceneVisual = fixture.sceneVisual(try fixture.scene())
        let product = fixture.productVisual

        try fixture.episode(visuals: [product, sceneVisual, product])
            .validatePlan(expectedBrief: fixture.brief, assets: fixture.assets)
        #expect(fixture.episode(visuals: [product, sceneVisual, product])
            .sceneLineTexts[fixture.lineID.uuidString] == fixture.fact.text)

        let invalidSlots: [[[String: Any]]] = [
            [SceneShotFixture.textNode(id: "line", slot: ["slot": "line", "id": UUID().uuidString])],
            [SceneShotFixture.textNode(id: "fact", slot: ["slot": "fact", "id": UUID().uuidString])],
            [SceneShotFixture.textNode(id: "label", slot: ["slot": "label", "name": "notALabel"])],
        ]
        for slots in invalidSlots {
            let invalid = fixture.sceneVisual(try fixture.scene(slots: slots))
            let episode = fixture.episode(visuals: [product, invalid, product])
            #expect(throws: CutPlanError.invalidVisual) {
                try episode.validatePlan(expectedBrief: fixture.brief, assets: fixture.assets)
            }
        }

        // Distinct EN/VI script line IDs are not paired and are refused with the closed edition reason.
        let viLineID = UUID()
        let distinct = fixture.episode(visuals: [product, sceneVisual, product], viLineID: viLineID)
        #expect(throws: CutPlanError.invalidEditions) {
            try distinct.validatePlan(expectedBrief: fixture.brief, assets: fixture.assets)
        }
        #expect(distinct.sceneLineTexts[fixture.lineID.uuidString] == nil)
        #expect(distinct.sceneLineTexts[viLineID.uuidString] == nil)
        #expect(distinct.sceneLineIDs(for: .en).isEmpty)
        #expect(distinct.sceneLineIDs(for: .vi).isEmpty)

        // A line ID with no counterpart in the other edition still fails that edition's validation.
        let englishOnlyScene = fixture.sceneVisual(try fixture.scene())
        let englishOnly = Episode(id: fixture.episodeID, brief: fixture.brief, canonRevisionID: fixture.canonID,
                                  shots: fixture.episode(visuals: [product, englishOnlyScene, product]).shots,
                                  editions: [
                                      .init(language: .en, script: [.init(id: fixture.lineID, text: fixture.fact.text.en, factID: fixture.factID)]),
                                      .init(language: .vi, script: [.init(id: UUID(), text: fixture.brief.productName)]),
                                  ])
        #expect(throws: CutPlanError.invalidEditions) {
            try englishOnly.validatePlan(expectedBrief: fixture.brief, assets: fixture.assets)
        }
    }

    @Test("cross-edition line IDs pair only explicit one-to-one identities")
    func crossEditionLineIDsMustMatchExplicitIDsOneToOne() throws {
        let price = ProductFact(id: UUID(), text: .init(en: "Price is low.", vi: "Giá thấp."))
        let weight = ProductFact(id: UUID(), text: .init(en: "Weight is light.", vi: "Trọng lượng nhẹ."))
        func makeEpisode(lineID: UUID, scripts: [(EditionLanguage, [ScriptLine])], facts: [ProductFact]) -> (episode: Episode, brief: ProductBrief) {
            let brief = ProductBrief(text: "Review the Cam Flask.", productName: "Cam Flask", facts: facts)
            let scene = SceneV1(style: .review, nodes: [
                .init(id: "line", kind: .text, x: 0.5, y: 0.5, slot: .line(lineID.uuidString),
                      size: 0.08, color: "#FFFFFF", align: .center, weight: .bold),
            ])
            let visual = ShotVisual(template: .scene, palette: .neutral, layers: [.scene(scene)])
            let product = ShotVisual(template: .productCard, palette: .neutral, layers: [.productName])
            let ranges = [FrameRange(start: 0, end: 300), .init(start: 300, end: 600), .init(start: 600, end: 900)]
            let shots = zip(ranges, [visual, product, product]).map { Shot(id: UUID(), range: $0, visual: $1) }
            let editions = scripts.map { CutEdition(language: $0.0, script: $0.1) }
            return (Episode(id: UUID(), brief: brief, canonRevisionID: UUID(), shots: shots, editions: editions), brief)
        }

        // EN [a:A, b:B], VI [a:B, c:A]: conflicting shared ID a and positionless b/c are refused.
        let a = UUID(), b = UUID(), c = UUID()
        let crossedScripts: [(EditionLanguage, [ScriptLine])] = [
            (.en, [.init(id: a, text: price.text.en, factID: price.id), .init(id: b, text: weight.text.en, factID: weight.id)]),
            (.vi, [.init(id: a, text: weight.text.vi, factID: weight.id), .init(id: c, text: price.text.vi, factID: price.id)]),
        ]
        let crossed = makeEpisode(lineID: a, scripts: crossedScripts, facts: [price, weight])
        #expect(crossed.episode.sceneLineTexts[a.uuidString] == nil)
        #expect(crossed.episode.sceneLineTexts[b.uuidString] == nil)
        #expect(crossed.episode.sceneLineTexts[c.uuidString] == nil)
        #expect(crossed.episode.sceneLineIDs(for: .en).isEmpty)
        #expect(throws: CutPlanError.invalidEditions) { try crossed.episode.validatePlan(expectedBrief: crossed.brief, assets: []) }
        let crossedB = makeEpisode(lineID: b, scripts: crossedScripts, facts: [price, weight])
        let crossedC = makeEpisode(lineID: c, scripts: crossedScripts, facts: [price, weight])
        #expect(throws: CutPlanError.invalidEditions) { try crossedB.episode.validatePlan(expectedBrief: crossedB.brief, assets: []) }
        #expect(throws: CutPlanError.invalidEditions) { try crossedC.episode.validatePlan(expectedBrief: crossedC.brief, assets: []) }

        // EN [x:A], VI [x:A, y:A]: x pairs one-to-one; y has no EN occurrence and is refused.
        let x = UUID(), y = UUID()
        let asymmetricScripts: [(EditionLanguage, [ScriptLine])] = [
            (.en, [.init(id: x, text: price.text.en, factID: price.id)]),
            (.vi, [.init(id: x, text: price.text.vi, factID: price.id), .init(id: y, text: price.text.vi, factID: price.id)]),
        ]
        let oneToOne = makeEpisode(lineID: x, scripts: asymmetricScripts, facts: [price])
        #expect(oneToOne.episode.sceneLineTexts[x.uuidString] == price.text)
        #expect(oneToOne.episode.sceneLineTexts[y.uuidString] == nil)
        #expect(oneToOne.episode.sceneLineIDs(for: .en) == [x.uuidString])
        #expect(oneToOne.episode.sceneLineIDs(for: .vi) == [x.uuidString])
        #expect(throws: CutPlanError.invalidEditions) { try oneToOne.episode.validatePlan(expectedBrief: oneToOne.brief, assets: []) }
        let unpairedY = makeEpisode(lineID: y, scripts: asymmetricScripts, facts: [price])
        #expect(throws: CutPlanError.invalidEditions) { try unpairedY.episode.validatePlan(expectedBrief: unpairedY.brief, assets: []) }

        // Explicit product-name line IDs pair regardless of script position.
        let productLineID = UUID(), factLineID = UUID()
        let movedProductScripts: [(EditionLanguage, [ScriptLine])] = [
            (.en, [.init(id: productLineID, text: "Cam Flask"),
                   .init(id: factLineID, text: price.text.en, factID: price.id)]),
            (.vi, [.init(id: factLineID, text: price.text.vi, factID: price.id),
                   .init(id: productLineID, text: "Cam Flask")]),
        ]
        let movedProduct = makeEpisode(lineID: productLineID, scripts: movedProductScripts, facts: [price])
        #expect(movedProduct.episode.sceneLineTexts[productLineID.uuidString] == .init(en: "Cam Flask", vi: "Cam Flask"))
        #expect(throws: CutPlanError.invalidEditions) { try movedProduct.episode.validatePlan(expectedBrief: movedProduct.brief, assets: []) }
    }

    @Test("scene camera track converts to frame-based CameraKeyframes")
    func sceneCameraConvertsToFrameKeyframes() throws {
        let fixture = SceneShotFixture()
        let scene = try fixture.scene()

        let keyframes = scene.cameraKeyframes(frameCount: 300)
        #expect(keyframes == [
            CameraKeyframe(frame: 0, scale: 1, x: 0, y: 0),
            CameraKeyframe(frame: 150, scale: 1.2, x: 0.1, y: -0.1),
            CameraKeyframe(frame: 299, scale: 1.05, x: 0.02, y: -0.02),
        ])

        // Endpoints map into the shot's own half-open frame range for shorter shots too.
        let shorter = scene.cameraKeyframes(frameCount: 120)
        #expect(shorter.map(\.frame) == [0, 60, 119])

        let visual = ShotVisual(template: .scene, palette: .neutral, layers: [.scene(scene)], keyframes: keyframes)
        let product = fixture.productVisual
        try fixture.episode(visuals: [product, visual, product])
            .validatePlan(expectedBrief: fixture.brief, assets: fixture.assets)
    }

    @Test("scene canonical bytes are stable sorted JSON at most 64 KiB")
    func sceneCanonicalBytesAreStableAndBounded() throws {
        let fixture = SceneShotFixture()
        let first = try fixture.scene(ordering: [])
        let second = try fixture.scene(ordering: [.prettyPrinted, .sortedKeys])

        let canonical = first.canonicalBytes
        #expect(!canonical.isEmpty)
        #expect(canonical == first.canonicalBytes)
        #expect(canonical == second.canonicalBytes)
        #expect(canonical.count <= 64 * 1024)
        #expect(first == second)

        let decoded = try JSONDecoder().decode(SceneV1.self, from: JSONEncoder().encode(first))
        #expect(decoded == first)
        #expect(decoded.canonicalBytes == canonical)

        let text = String(decoding: canonical, as: UTF8.self)
        #expect(!text.contains("\n"))
        var cursor = text.startIndex
        for key in [#""camera""#, #""nodes""#, #""palette""#, #""style""#, #""version""#] {
            let range = try #require(text.range(of: key, range: cursor..<text.endIndex))
            #expect(range.lowerBound >= cursor)
            cursor = range.upperBound
        }
    }
}
