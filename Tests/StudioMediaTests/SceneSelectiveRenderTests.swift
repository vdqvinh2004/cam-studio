import Foundation
import StudioCore
import Testing
@testable import StudioMedia

// T065 (002-scene-dsl): replacing one scene shot rewrites only that shot's render media. Every
// other shot in the mixed cut keeps its exact accepted digest and bytes (FR-018, SC-009).
// Gated until T029 dispatches scene shots from ShotRenderer.

private struct SceneSelectiveFixture {
    let head = UUID()
    let targetIndex: Int
    let episode: Episode
    let originalScene: SceneV1
    let replacement: SceneV1
    let assets: [MediaAdmission.Admitted]
    let acceptedBytes: [String: Data]
    let originalTargetBytes: Data

    var targetID: UUID { episode.shots[targetIndex].id }

    init(targetIndex: Int, renderOriginal: Bool) async throws {
        self.targetIndex = targetIndex
        originalScene = Self.scene(
            background: SceneBackground(top: "#000000", bottom: "#000000"),
            palette: ["#E85D2A"],
            nodes: [
                SceneNode(id: "card", kind: .rect, x: 0.1, y: 0.1, w: 0.8, h: 0.8, fill: "p0")
            ])
        replacement = Self.scene(
            background: SceneBackground(top: "#0B1F33", bottom: "#000000"),
            palette: ["#2D9CDB"],
            nodes: [
                SceneNode(id: "badge", kind: .ellipse, cx: 0.5, cy: 0.45, rx: 0.3, ry: 0.22, fill: "p0")
            ])
        let otherScene = Self.scene(
            background: SceneBackground(top: "#101010", bottom: "#202020"),
            palette: ["#F2C94C"],
            nodes: [
                SceneNode(id: "stripe", kind: .rect, x: 0.15, y: 0.6, w: 0.7, h: 0.12, fill: "p0")
            ])
        let ranges: [FrameRange]
        switch targetIndex {
        case 0:
            ranges = [.init(start: 0, end: 3), .init(start: 3, end: 303),
                      .init(start: 303, end: 603), .init(start: 603, end: 900)]
        default:
            ranges = [.init(start: 0, end: 3), .init(start: 3, end: 6),
                      .init(start: 6, end: 453), .init(start: 453, end: 900)]
        }
        let visuals: [ShotVisual] = [
            .init(template: .scene, palette: .neutral, layers: [.scene(originalScene)]),
            .init(template: .productCard, palette: .warm, layers: [.accent, .productName]),
            .init(template: .scene, palette: .cool, layers: [.scene(otherScene)], grade: .darker),
            .init(template: .productCard, palette: .cool, layers: [.productName]),
        ]
        var accepted: [MediaAdmission.Admitted] = []
        var shots: [Shot] = []
        for index in ranges.indices {
            var shot = Shot(id: UUID(), range: ranges[index], visual: visuals[index])
            let render: MediaAdmission.Admitted
            if index == targetIndex && renderOriginal {
                render = try await ReviewExport.renderShot(shot, productName: "Cam Flask", assets: [], mode: .photoAndNative)
            } else {
                render = Self.acceptedRender(tag: "shot-\(index)")
            }
            shot = Shot(id: shot.id, range: shot.range, visual: shot.visual, renderAssetDigest: render.asset.digest)
            accepted.append(render)
            shots.append(shot)
        }
        let script = [ScriptLine(id: UUID(), text: "Cam Flask")]
        let editions = [CutEdition(language: .en, script: script), CutEdition(language: .vi, script: script)]
        episode = Episode(id: UUID(), brief: ProductBrief(text: "Review the Cam Flask.", productName: "Cam Flask"),
                          canonRevisionID: UUID(), shots: shots, editions: editions)
        assets = accepted
        acceptedBytes = Dictionary(uniqueKeysWithValues: accepted.map { ($0.asset.digest, $0.bytes) })
        originalTargetBytes = accepted[targetIndex].bytes
    }

    static func scene(background: SceneBackground, palette: [String], nodes: [SceneNode]) -> SceneV1 {
        SceneV1(style: .flat, palette: palette, background: background, nodes: nodes)
    }

    static func acceptedRender(tag: String) -> MediaAdmission.Admitted {
        let bytes = Data("accepted render media \(tag)".utf8)
        let asset = Asset(digest: Asset.sha256(of: bytes), kind: .shotRender, format: .mp4,
                          provenance: .init(origin: .rendered(engine: "Fixture", revision: "1"),
                                            source: "Synthetic fixture", rights: "Test-owned"),
                          exportUse: .cleared)
        return MediaAdmission.Admitted(asset: asset, bytes: bytes)
    }

    func intent(scene: SceneV1? = nil) -> EditIntent {
        .init(baseRevisionID: head, episodeID: episode.id,
              operation: .replaceScene(shotID: targetID, scene: scene ?? replacement))
    }
}

@Suite("Scene shot selective render (T065)")
struct SceneSelectiveRenderTests {
    @Test("replacing a scene shot rewrites only its media and keeps the other three shots byte-identical",
          .disabled("T029 pending: ShotRenderer scene dispatch"))
    func sceneReplacementRewritesOnlyTargetShot() async throws {
        let fixture = try await SceneSelectiveFixture(targetIndex: 0, renderOriginal: true)
        let intent = fixture.intent()
        let scope = try intent.scope(in: fixture.episode, acceptedHead: fixture.head,
                                     assets: fixture.assets.map(\.asset))
        let beforeRecord = fixture.episode.record(revisionID: fixture.head)

        let candidate = try await SelectiveRender.apply(intent, to: fixture.episode, acceptedHead: fixture.head,
                                                        approvedScope: scope, assets: fixture.assets,
                                                        mode: .photoAndNative)

        let targetBefore = fixture.episode.shots[fixture.targetIndex]
        let targetAfter = candidate.episode.shots[fixture.targetIndex]
        let newRender = try #require(candidate.createdAssets.first)
        #expect(candidate.createdAssets.count == 1)
        #expect(newRender.asset.kind == .shotRender)
        #expect(newRender.asset.format == .mp4)
        #expect(Asset.sha256(of: newRender.bytes) == newRender.asset.digest)
        _ = try MediaAdmission.admit(newRender.asset, bytes: newRender.bytes)
        #expect(targetAfter.renderAssetDigest == newRender.asset.digest)
        #expect(targetAfter.renderAssetDigest != targetBefore.renderAssetDigest)
        #expect(newRender.bytes != fixture.originalTargetBytes)
        #expect(targetAfter.range == targetBefore.range)
        #expect(targetAfter.visual.template == .scene)
        #expect(targetAfter.visual.palette == targetBefore.visual.palette)
        #expect(targetAfter.visual.grade == targetBefore.visual.grade)
        #expect(targetAfter.visual.layers == [.scene(fixture.replacement)])
        #expect(targetAfter.visual.keyframes == fixture.replacement.cameraKeyframes(
            frameCount: targetBefore.range.end - targetBefore.range.start))

        for index in fixture.episode.shots.indices where index != fixture.targetIndex {
            let before = fixture.episode.shots[index]
            let after = candidate.episode.shots[index]
            #expect(after == before)
            let digest = try #require(after.renderAssetDigest)
            #expect(digest == before.renderAssetDigest)
            let stored = try #require(fixture.assets.first { $0.asset.digest == digest })
            #expect(stored.bytes == fixture.acceptedBytes[digest])
            #expect(!candidate.createdAssets.contains { $0.asset.digest == digest })
            #expect(candidate.scope.preservedIDs.contains(.shotRender(shotID: before.id)))
        }
        #expect(candidate.episode.editions == fixture.episode.editions)
        #expect(candidate.scope == scope)
        #expect(scope.targetIDs == [.shotRender(shotID: fixture.targetID)])
        #expect(scope.dependentIDs == [.visualPreview, .preview(language: .en), .preview(language: .vi),
                                      .export(language: .en), .export(language: .vi)])

        let afterRecord = candidate.episode.record(revisionID: fixture.head)
        let oldDigest = try #require(targetBefore.renderAssetDigest)
        #expect(Set(afterRecord.assetDigests).subtracting(beforeRecord.assetDigests)
                == Set([newRender.asset.digest]))
        #expect(Set(beforeRecord.assetDigests).subtracting(afterRecord.assetDigests) == Set([oldDigest]))
    }

    @Test("replacing a middle scene shot leaves the earlier scene and every other shot media byte-identical",
          .disabled("T029 pending: ShotRenderer scene dispatch"))
    func middleSceneReplacementPreservesOtherMedia() async throws {
        let fixture = try await SceneSelectiveFixture(targetIndex: 1, renderOriginal: false)
        let intent = fixture.intent()
        let scope = try intent.scope(in: fixture.episode, acceptedHead: fixture.head,
                                     assets: fixture.assets.map(\.asset))
        let beforeShots = fixture.episode.shots
        let beforeBytes = fixture.acceptedBytes

        let candidate = try await SelectiveRender.apply(intent, to: fixture.episode, acceptedHead: fixture.head,
                                                        approvedScope: scope, assets: fixture.assets,
                                                        mode: .photoAndNative)

        #expect(candidate.createdAssets.count == 1)
        let created = try #require(candidate.createdAssets.first)
        #expect(created.asset.kind == .shotRender)
        #expect(candidate.episode.shots[1].renderAssetDigest == created.asset.digest)
        #expect(candidate.episode.shots[1].renderAssetDigest != beforeShots[1].renderAssetDigest)
        #expect(candidate.episode.shots[1].visual.layers == [.scene(fixture.replacement)])
        #expect(candidate.episode.editions == fixture.episode.editions)

        for index in beforeShots.indices where index != 1 {
            #expect(candidate.episode.shots[index] == beforeShots[index])
            let digest = try #require(beforeShots[index].renderAssetDigest)
            #expect(fixture.acceptedBytes[digest] == beforeBytes[digest])
            #expect(!candidate.createdAssets.contains { $0.asset.digest == digest })
            #expect(candidate.scope.preservedIDs.contains(.shotRender(shotID: beforeShots[index].id)))
        }
        #expect(candidate.scope == scope)
    }
}
