import Foundation
import StudioCore
import Testing

// T064 (002-scene-dsl): scoped edits for scene shots invalidate only the target shot and refuse a stale base.

private struct SceneEditFixture {
    let base = UUID()
    let episode: Episode
    let originalScene: SceneV1
    let replacement: SceneV1
    let scenePhotoDigest = Asset.sha256(of: Data("scene image input".utf8))
    let replacementRenderDigest = Asset.sha256(of: Data("replacement scene render".utf8))

    init() throws {
        originalScene = try Self.scene(label: "price")
        replacement = try Self.scene(label: "verdict", style: .motion, camera: [
            ["t": 0.0, "scale": 1.0, "x": 0.0, "y": 0.0, "ease": "linear"],
            ["t": 1.0, "scale": 1.1, "x": 0.02, "y": 0.0, "ease": "out"],
        ])
        let otherScene = try Self.scene(label: "price", style: .flat)
        let photoDigest = Asset.sha256(of: Data("photo motion input".utf8))
        let ranges = [FrameRange(start: 0, end: 225), .init(start: 225, end: 450),
                      .init(start: 450, end: 675), .init(start: 675, end: 900)]
        let visuals: [ShotVisual] = [
            Self.visual(originalScene, palette: .neutral, grade: .neutral, frameCount: 225),
            .init(template: .productCard, palette: .warm, layers: [.productName]),
            Self.visual(otherScene, palette: .cool, grade: .darker, frameCount: 225),
            .init(template: .photoMotion, palette: .cool,
                  layers: [.photo(.init(assetDigest: photoDigest, illustrative: false))]),
        ]
        let shots = zip(ranges, visuals.enumerated()).map { range, pair in
            Shot(id: UUID(), range: range, visual: pair.element,
                 renderAssetDigest: Asset.sha256(of: Data("accepted shot \(pair.offset)".utf8)))
        }
        episode = Episode(id: UUID(), brief: .init(text: "Review the Cam Flask.", productName: "Cam Flask"),
                          canonRevisionID: UUID(), shots: shots,
                          editions: { let lineID = UUID(); return [.init(language: .en, script: [.init(id: lineID, text: "Cam Flask")]),
                                                                     .init(language: .vi, script: [.init(id: lineID, text: "Cam Flask")])] }())
    }

    static func scene(label: String, style: SceneStyle = .review,
                      camera: [[String: Any]] = []) throws -> SceneV1 {
        let object: [String: Any] = [
            "version": 1,
            "style": style.rawValue,
            "palette": ["#0B0D14"],
            "nodes": [
                ["id": "title", "kind": "text", "slot": ["slot": "label", "name": label],
                 "x": 0.5, "y": 0.5, "size": 0.08, "color": "p0", "align": "center", "weight": "bold"],
            ],
            "camera": camera,
        ]
        return try SceneV1.decode(JSONSerialization.data(withJSONObject: object))
    }

    static func visual(_ scene: SceneV1, palette: Palette, grade: ShotGrade, frameCount: Int) -> ShotVisual {
        .init(template: .scene, palette: palette, layers: [.scene(scene)],
              keyframes: scene.cameraKeyframes(frameCount: frameCount), grade: grade)
    }

    var shotID: UUID { episode.shots[0].id }

    func intent(shotID: UUID? = nil, scene: SceneV1? = nil) -> EditIntent {
        .init(baseRevisionID: base, episodeID: episode.id,
              operation: .replaceScene(shotID: shotID ?? self.shotID, scene: scene ?? replacement))
    }

    func candidate(renderDigest: String? = nil) -> Episode {
        var shots = episode.shots
        let old = shots[0]
        shots[0] = Shot(id: old.id, range: old.range,
                        visual: Self.visual(replacement, palette: old.visual.palette, grade: old.visual.grade,
                                            frameCount: old.range.end - old.range.start),
                        renderAssetDigest: renderDigest ?? replacementRenderDigest)
        return Episode(id: episode.id, brief: episode.brief, canonRevisionID: episode.canonRevisionID,
                       shots: shots, editions: episode.editions)
    }
}

@Suite("Scene shot scoped edit (T064)")
struct SceneScopedEditTests {
    @Test("regenerating one scene shot invalidates only that shot and downstream visual outputs")
    func sceneOnlyInvalidatesTargetShot() throws {
        let fixture = try SceneEditFixture()
        let intent = fixture.intent()
        let scope = try intent.scope(in: fixture.episode, acceptedHead: fixture.base, assets: [])

        #expect(scope.targetIDs == [.shotRender(shotID: fixture.shotID)])
        #expect(scope.dependentIDs == [.visualPreview, .preview(language: .en), .preview(language: .vi),
                                      .export(language: .en), .export(language: .vi)])
        #expect(!scope.preservedIDs.contains(.shotRender(shotID: fixture.shotID)))
        for shot in fixture.episode.shots.dropFirst() {
            #expect(scope.preservedIDs.contains(.shotRender(shotID: shot.id)))
        }
        #expect(scope.preservedIDs.contains(.narration(language: .en)))
        #expect(scope.preservedIDs.contains(.narration(language: .vi)))
        #expect(scope.preservedIDs.contains(.captions(language: .en)))
        #expect(scope.preservedIDs.contains(.captions(language: .vi)))
        #expect(scope.preservedIDs.contains(.mix(language: .en)))
        #expect(scope.preservedIDs.contains(.mix(language: .vi)))
        #expect(scope.preservedIDs.contains(.music))
        #expect(scope.preservedIDs.isDisjoint(with: scope.affectedIDs))
    }

    @Test("a stale base or unresolvable scene edit is refused")
    func staleBaseAndInvalidTargetsAreRefused() throws {
        let fixture = try SceneEditFixture()
        let intent = fixture.intent()
        #expect(throws: ScopedEditError.staleBase) {
            try intent.scope(in: fixture.episode, acceptedHead: UUID(), assets: [])
        }
        #expect(throws: ScopedEditError.staleBase) {
            try intent.validateResult(fixture.candidate(), against: fixture.episode, acceptedHead: UUID(), assets: [])
        }

        let wrongEpisode = EditIntent(baseRevisionID: fixture.base, episodeID: UUID(), operation: intent.operation)
        #expect(throws: ScopedEditError.invalidTarget) {
            try wrongEpisode.scope(in: fixture.episode, acceptedHead: fixture.base, assets: [])
        }
        let missingShot = fixture.intent(shotID: UUID())
        #expect(throws: ScopedEditError.invalidTarget) {
            try missingShot.scope(in: fixture.episode, acceptedHead: fixture.base, assets: [])
        }
        let noChange = fixture.intent(scene: fixture.originalScene)
        #expect(throws: ScopedEditError.noChange) {
            try noChange.scope(in: fixture.episode, acceptedHead: fixture.base, assets: [])
        }
    }

    @Test("result validation accepts only the target scene replacement and rejects tampering")
    func validateResultPreservesOtherShotsAndEditions() throws {
        let fixture = try SceneEditFixture()
        let intent = fixture.intent()
        let valid = fixture.candidate()
        try intent.validateResult(valid, against: fixture.episode, acceptedHead: fixture.base, assets: [])
        #expect(valid.shots[0].visual == SceneEditFixture.visual(
            fixture.replacement, palette: .neutral, grade: .neutral, frameCount: 225))
        #expect(Array(valid.shots.dropFirst()) == Array(fixture.episode.shots.dropFirst()))

        func episode(_ shots: [Shot], editions: [CutEdition]? = nil) -> Episode {
            .init(id: fixture.episode.id, brief: fixture.episode.brief,
                  canonRevisionID: fixture.episode.canonRevisionID, shots: shots,
                  editions: editions ?? fixture.episode.editions)
        }

        var tamperedShot = valid.shots
        let other = tamperedShot[1]
        tamperedShot[1] = Shot(id: other.id, range: other.range, visual: other.visual,
                               renderAssetDigest: Asset.sha256(of: Data("tampered other shot".utf8)))
        #expect(throws: ScopedEditError.changedPreservedInputs) {
            try intent.validateResult(episode(tamperedShot), against: fixture.episode,
                                      acceptedHead: fixture.base, assets: [])
        }

        var tamperedTarget = valid.shots
        let target = tamperedTarget[0]
        tamperedTarget[0] = Shot(id: target.id, range: .init(start: 0, end: 224), visual: target.visual,
                                 renderAssetDigest: target.renderAssetDigest)
        #expect(throws: ScopedEditError.changedPreservedInputs) {
            try intent.validateResult(episode(tamperedTarget), against: fixture.episode,
                                      acceptedHead: fixture.base, assets: [])
        }

        let wrongKeyframes = ShotVisual(template: .scene, palette: target.visual.palette,
                                        layers: [.scene(fixture.replacement)], keyframes: [], grade: target.visual.grade)
        tamperedTarget[0] = Shot(id: target.id, range: target.range, visual: wrongKeyframes,
                                 renderAssetDigest: target.renderAssetDigest)
        #expect(throws: ScopedEditError.changedPreservedInputs) {
            try intent.validateResult(episode(tamperedTarget), against: fixture.episode,
                                      acceptedHead: fixture.base, assets: [])
        }

        tamperedTarget[0] = Shot(id: target.id, range: target.range,
                                 visual: SceneEditFixture.visual(fixture.replacement, palette: .warm,
                                                                 grade: .neutral, frameCount: 225),
                                 renderAssetDigest: target.renderAssetDigest)
        #expect(throws: ScopedEditError.changedPreservedInputs) {
            try intent.validateResult(episode(tamperedTarget), against: fixture.episode,
                                      acceptedHead: fixture.base, assets: [])
        }

        var editions = fixture.episode.editions
        let firstLine = editions[0].script[0]
        editions[0] = CutEdition(language: editions[0].language,
                                 script: [ScriptLine(id: firstLine.id, text: "Changed text")],
                                 voice: editions[0].voice, captions: editions[0].captions,
                                 mixAssetDigest: editions[0].mixAssetDigest)
        #expect(throws: ScopedEditError.changedPreservedInputs) {
            try intent.validateResult(episode(valid.shots, editions: editions), against: fixture.episode,
                                      acceptedHead: fixture.base, assets: [])
        }
    }

    @Test("scene image nodes are dependencies of only their own shot")
    func sceneImageAssetsAreShotDependencies() throws {
        let fixture = try SceneEditFixture()
        let object: [String: Any] = [
            "version": 1,
            "style": "review",
            "palette": ["#0B0D14"],
            "nodes": [
                ["id": "title", "kind": "text", "slot": ["slot": "label", "name": "price"],
                 "x": 0.5, "y": 0.5, "size": 0.08, "color": "p0", "align": "center", "weight": "bold"],
                ["id": "photo", "kind": "image", "assetDigest": fixture.scenePhotoDigest,
                 "x": 0.5, "y": 0.5, "w": 1.0, "h": 1.0, "fit": "cover"],
            ],
        ]
        let sceneWithImage = try SceneV1.decode(JSONSerialization.data(withJSONObject: object))
        let visual = SceneEditFixture.visual(sceneWithImage, palette: .neutral, grade: .neutral, frameCount: 225)
        var shots = fixture.episode.shots
        let first = shots[0]
        shots[0] = Shot(id: first.id, range: first.range, visual: visual, renderAssetDigest: first.renderAssetDigest)
        let episode = Episode(id: fixture.episode.id, brief: fixture.episode.brief,
                              canonRevisionID: fixture.episode.canonRevisionID, shots: shots,
                              editions: fixture.episode.editions)
        let graph = try ArtifactGraph.review(episode)
        #expect(graph.dependencies[.shotRender(shotID: first.id)] == [.photo(digest: fixture.scenePhotoDigest)])
        #expect(!graph.dependencies[.shotRender(shotID: shots[2].id)]!.contains(.photo(digest: fixture.scenePhotoDigest)))
        let intent = fixture.intent()
        let scope = try intent.scope(in: episode, acceptedHead: fixture.base, assets: [])
        #expect(scope.preservedIDs.contains(.photo(digest: fixture.scenePhotoDigest)))
        #expect(scope.preservedIDs.contains(.shotRender(shotID: shots[1].id)))
        #expect(scope.preservedIDs.contains(.shotRender(shotID: shots[2].id)))
        #expect(scope.preservedIDs.contains(.shotRender(shotID: shots[3].id)))
    }

    @Test("a replacement scene's unreferenced photo is admitted and linked without dirtying it")
    func replacementScenePhotoDependencyIsProspectiveScopeInput() throws {
        let fixture = try SceneEditFixture()
        let photoDigest = Asset.sha256(of: Data("unreferenced cleared project photo".utf8))
        let scene = SceneV1(style: .review, palette: ["#0B0D14"], nodes: [
            SceneNode(id: "photo", kind: .image, x: 0, y: 0, w: 1, h: 1,
                      assetDigest: photoDigest, fit: .cover),
        ])
        let target = fixture.episode.shots[1].id
        let intent = EditIntent(baseRevisionID: fixture.base, episodeID: fixture.episode.id,
                                operation: .replaceScene(shotID: target, scene: scene))
        #expect(!fixture.episode.record(revisionID: UUID()).assetDigests.contains(photoDigest))
        #expect(intent.prospectiveInputAssetDigests == [photoDigest])

        let scope = try intent.scope(in: fixture.episode, acceptedHead: fixture.base, assets: [])
        #expect(scope.targetIDs == [.shotRender(shotID: target)])
        #expect(scope.preservedIDs.contains(.photo(digest: photoDigest)))
        #expect(!scope.affectedIDs.contains(.photo(digest: photoDigest)))
        for shot in fixture.episode.shots where shot.id != target {
            #expect(scope.preservedIDs.contains(.shotRender(shotID: shot.id)))
        }

        var shots = fixture.episode.shots
        let first = shots[0]
        shots[0] = Shot(id: first.id, range: first.range,
                        visual: .init(template: .scene, palette: .neutral, layers: [.scene(scene)],
                                      keyframes: scene.cameraKeyframes(frameCount: first.range.end - first.range.start)),
                        renderAssetDigest: first.renderAssetDigest)
        let episode = Episode(id: fixture.episode.id, brief: fixture.episode.brief,
                              canonRevisionID: fixture.episode.canonRevisionID, shots: shots,
                              editions: fixture.episode.editions)
        #expect(episode.record(revisionID: UUID()).assetDigests.contains(photoDigest))
    }

    @Test("short-spaced camera keys project to distinct frames and the replacement validates")
    func shortSpacedCameraKeysProjectToStrictlyIncreasingFrames() throws {
        let scene = SceneV1(style: .review, palette: ["#0B0D14"], nodes: [
            SceneNode(id: "card", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "p0"),
        ], camera: [
            .init(t: 0, scale: 1),
            .init(t: 0.001, scale: 1.1),
            .init(t: 1, scale: 1.2),
        ])
        let brief = ProductBrief(text: "Review the Cam Flask.", productName: "Cam Flask")
        let product = ShotVisual(template: .productCard, palette: .neutral, layers: [.productName])
        let ranges = [FrameRange(start: 0, end: 150), .init(start: 150, end: 300),
                      .init(start: 300, end: 600), .init(start: 600, end: 900)]
        let shots = ranges.map { Shot(id: UUID(), range: $0, visual: product) }
        let canonID = UUID()
        let lineID = UUID()
        let editions = [EditionLanguage.en, .vi].map { language in
            CutEdition(language: language, script: [ScriptLine(id: lineID, text: brief.productName)])
        }
        let episode = Episode(id: UUID(), brief: brief, canonRevisionID: canonID, shots: shots, editions: editions)
        let target = shots[0].id
        let intent = EditIntent(baseRevisionID: canonID, episodeID: episode.id,
                                operation: .replaceScene(shotID: target, scene: scene))
        let scope = try intent.scope(in: episode, acceptedHead: canonID, assets: [])
        #expect(scope.targetIDs == [.shotRender(shotID: target)])

        let keyframes = scene.cameraKeyframes(frameCount: 150)
        #expect(keyframes.map(\.frame) == [0, 1, 149])
        #expect(scene.camera.map(\.t) == [0, 0.001, 1])

        var candidateShots = shots
        let visual = ShotVisual(template: .scene, palette: .neutral, layers: [.scene(scene)],
                                keyframes: keyframes, grade: .neutral)
        candidateShots[0] = Shot(id: target, range: shots[0].range, visual: visual)
        let candidate = Episode(id: episode.id, brief: brief, canonRevisionID: canonID,
                                shots: candidateShots, editions: editions)
        try intent.validateResult(candidate, against: episode, acceptedHead: canonID, assets: [])
        try candidate.validatePlan(expectedBrief: brief, assets: [])
        #expect(visual.layers == [.scene(scene)])
    }
}
