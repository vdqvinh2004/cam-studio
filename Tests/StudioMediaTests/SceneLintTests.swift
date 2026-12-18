import Foundation
import StudioCore
import Testing
@testable import StudioMedia

// T046 (002-scene-dsl): fixed lint tests for FR-012, SC-007: text fit in EN and VI, contrast below
// 4.5:1, safe margins under 6% of canvas, off-canvas items, heavy overlap of a text box above 25%
// of its area, and empty shot. Checks run without a model.
//
// `SceneLint` and its EN/VI finding text live in `Sources/StudioMedia/SceneLint.swift` (T049/T050).

private enum LintFixtures {
    static let shortText = LocalizedText(en: "Hi", vi: "Chào")
    static let longEnglish = String(repeating: "Wide ", count: 24)
    static let longVietnamese = String(repeating: "Rộng ", count: 24)

    static let productInput = LocalizedText(en: "Bình Sao brass filter", vi: "Phin lọc đồng Bình Sao")

    static func text(_ id: String, slot: SceneTextSlot = .productName, color: String = "#FFFFFF",
                     size: Double = 0.06, x: Double = 0.5, y: Double = 0.5,
                     align: SceneTextAlign = .center, weight: SceneTextWeight = .bold) -> SceneNode {
        SceneNode(id: id, kind: .text, x: x, y: y, slot: slot, size: size, color: color,
                  align: align, weight: weight)
    }

    static func rect(_ id: String, x: Double, y: Double, w: Double, h: Double,
                     fill: String = "#334455") -> SceneNode {
        SceneNode(id: id, kind: .rect, x: x, y: y, w: w, h: h, fill: fill)
    }

    static func ellipse(_ id: String, cx: Double, cy: Double, rx: Double, ry: Double) -> SceneNode {
        SceneNode(id: id, kind: .ellipse, cx: cx, cy: cy, rx: rx, ry: ry, fill: "#334455")
    }

    static func scene(background: SceneBackground = .black, nodes: [SceneNode]) -> SceneV1 {
        SceneV1(style: .flat, background: background, nodes: nodes)
    }

    static let clean = scene(nodes: [
        rect("card", x: 0.2, y: 0.1, w: 0.3, h: 0.15, fill: "#111111"),
        text("title"),
    ])

    static let overflowEnglish = scene(nodes: [text("title", size: 0.1)])
    static let overflowVietnamese = scene(nodes: [text("title", slot: .line("l1"), size: 0.1)])
    static let lowContrast = scene(background: SceneBackground(top: "#FFFFFF", bottom: "#FFFFFF"),
                                   nodes: [text("title", color: "#F0F0F0")])
    static let tightMargin = scene(nodes: [text("title", x: 0.02, align: .left)])
    static let offCanvas = scene(nodes: [
        rect("ghost", x: 1.5, y: 0.5, w: 0.2, h: 0.2, fill: "#FFFFFF"),
        ellipse("ghost-oval", cx: -0.5, cy: 0.5, rx: 0.1, ry: 0.1),
    ])
    static let heavyOverlap = scene(nodes: [
        text("title"),
        rect("plate", x: 0.3, y: 0.35, w: 0.4, h: 0.3, fill: "#334455"),
    ])
    static let empty = scene(nodes: [])
}

@Suite("Scene lint fixtures (T046)")
struct SceneLintFixtureTests {
    @Test("stored slot text provides distinct EN and VI copy within the 140-character limit")
    func slotTextFixtures() throws {
        let input = try SceneReferenceFixtures.slotTextInput()
        for text in [input.productName, input.lines["l1"], input.lines["l2"],
                     input.facts["f1"], input.facts["f2"], input.facts["f3"],
                     input.facts["f4"], input.facts["f5"]].compactMap({ $0 }) {
            #expect(!text.en.isEmpty)
            #expect(!text.vi.isEmpty)
            #expect(text.en.count <= SceneLimits.maxTextCharacters)
            #expect(text.vi.count <= SceneLimits.maxTextCharacters)
            #expect(text.vi.unicodeScalars.contains { $0.value > 127 })
        }
        #expect(LintFixtures.longEnglish.count <= SceneLimits.maxTextCharacters)
        #expect(LintFixtures.longVietnamese.count <= SceneLimits.maxTextCharacters)
        #expect(LintFixtures.longEnglish != LintFixtures.longVietnamese)
        #expect(LintFixtures.shortText.en != LintFixtures.shortText.vi)
    }

    @Test("lint fixture scenes encode and decode as valid SceneV1 values with the intended slots")
    func fixtureScenesRoundTrip() throws {
        let scenes: [SceneV1] = [LintFixtures.clean, LintFixtures.overflowEnglish,
                                 LintFixtures.overflowVietnamese, LintFixtures.lowContrast,
                                 LintFixtures.tightMargin, LintFixtures.offCanvas,
                                 LintFixtures.heavyOverlap, LintFixtures.empty]
        for scene in scenes {
            let decoded = try SceneV1.decode(scene.canonicalBytes)
            #expect(decoded == scene)
        }
        let title = try #require(LintFixtures.clean.nodes.first { $0.id == "title" })
        #expect(title.kind == .text)
        #expect(title.slot == .productName)
        let line = try #require(LintFixtures.overflowVietnamese.nodes.first)
        #expect(line.slot == .line("l1"))
        #expect(LintFixtures.empty.nodes.isEmpty)
        #expect(LintFixtures.offCanvas.nodes.count == 2)
    }
}


private func makeInput(productName: LocalizedText = LintFixtures.shortText,
                       lines: [String: LocalizedText] = [:],
                       facts: [String: LocalizedText] = [:],
                       images: [String: SceneLint.ImageInfo] = [:]) -> SceneLint.Input {
    SceneLint.Input(productName: productName, lines: lines, facts: facts, images: images)
}

private func admittedLintImage(_ bytes: Data) throws -> (asset: Asset, info: SceneLint.ImageInfo) {
    let asset = Asset(digest: Asset.sha256(of: bytes), kind: .photo, format: .png,
                      provenance: .init(origin: .userImport, source: "Synthetic fixture", rights: "Test-owned"),
                      exportUse: .cleared)
    let admitted = try MediaAdmission.admit(asset, bytes: bytes)
    let info = try #require(SceneLint.imageInfo(for: admitted.asset, bytes: admitted.bytes))
    return (admitted.asset, info)
}

private func findings(_ scene: SceneV1, _ input: SceneLint.Input) -> [Finding] {
    SceneLint.findings(in: scene, input: input)
}

private func expectBilingualLintFindings(_ result: [Finding], sourceLocation: SourceLocation = #_sourceLocation) {
    for finding in result {
        #expect(finding.source == .lint, sourceLocation: sourceLocation)
        #expect(!finding.text.en.isEmpty, sourceLocation: sourceLocation)
        #expect(!finding.text.vi.isEmpty, sourceLocation: sourceLocation)
        #expect(finding.text.en != finding.text.vi, "finding text must be EN and VI", sourceLocation: sourceLocation)
    }
}

@Suite("Scene lint behaviour (T046)")
struct SceneLintBehaviourTests {
    @Test("fixed thresholds are 4.5:1 contrast, 6% margins, 25% text overlap and 30% object overlap")
    func policyThresholds() {
        #expect(SceneLint.Policy.minContrastRatio == 4.5)
        #expect(SceneLint.Policy.safeMarginFraction == 0.06)
        #expect(SceneLint.Policy.maxTextOverlapFraction == 0.25)
        #expect(SceneLint.Policy.maxObjectOverlapFraction == 0.30)
    }

    @Test("a safe, high-contrast scene with readable short text has no findings")
    func cleanSceneHasNoFindings() {
        let input = makeInput(productName: LintFixtures.productInput,
                              lines: ["l1": LintFixtures.shortText],
                              facts: ["f1": LintFixtures.shortText])
        let result = findings(LintFixtures.clean, input)
        expectBilingualLintFindings(result)
        #expect(result.isEmpty, "clean scene findings: \(result)")
    }

    @Test("long English text overflows even when the Vietnamese edition is short")
    func englishTextOverflow() {
        let input = makeInput(productName: LocalizedText(en: LintFixtures.longEnglish,
                                                         vi: LintFixtures.shortText.vi))
        let result = findings(LintFixtures.overflowEnglish, input)
        expectBilingualLintFindings(result)
        #expect(result.contains { $0.kind == .textOverflow && $0.nodeID == "title" })
    }

    @Test("long Vietnamese text overflows even when the English edition is short")
    func vietnameseTextOverflow() {
        let input = makeInput(lines: ["l1": LocalizedText(en: LintFixtures.shortText.en,
                                                         vi: LintFixtures.longVietnamese)])
        let result = findings(LintFixtures.overflowVietnamese, input)
        expectBilingualLintFindings(result)
        #expect(result.contains { $0.kind == .textOverflow && $0.nodeID == "title" })
    }

    @Test("text that fits both editions does not report overflow")
    func shortTextFits() {
        let result = findings(LintFixtures.clean, makeInput(productName: LintFixtures.shortText))
        #expect(!result.contains { $0.kind == .textOverflow })
    }

    @Test("light text on a white backdrop reports contrast below 4.5:1")
    func lowContrastFails() {
        let result = findings(LintFixtures.lowContrast, makeInput())
        expectBilingualLintFindings(result)
        #expect(result.contains { $0.kind == .contrast && $0.nodeID == "title" })
    }

    @Test("white on black passes and the contrast cut sits at 4.5:1")
    func contrastThreshold() {
        let white = SceneBackground(top: "#FFFFFF", bottom: "#FFFFFF")
        let passing = LintFixtures.scene(background: white, nodes: [LintFixtures.text("title", color: "#767676")])
        let failing = LintFixtures.scene(background: white, nodes: [LintFixtures.text("title", color: "#777777")])
        let high = LintFixtures.scene(nodes: [LintFixtures.text("title", color: "#FFFFFF")])
        #expect(!findings(passing, makeInput()).contains { $0.kind == .contrast })
        #expect(findings(failing, makeInput()).contains { $0.kind == .contrast && $0.nodeID == "title" })
        #expect(!findings(high, makeInput()).contains { $0.kind == .contrast })
    }

    @Test("text closer than 6% of the canvas to an edge reports a margin finding")
    func safeMargins() {
        let left = findings(LintFixtures.tightMargin, makeInput())
        expectBilingualLintFindings(left)
        #expect(left.contains { $0.kind == .margin && $0.nodeID == "title" })

        let rightScene = LintFixtures.scene(nodes: [LintFixtures.text("title", x: 0.98, align: .right)])
        let right = findings(rightScene, makeInput())
        #expect(right.contains { $0.kind == .margin && $0.nodeID == "title" })

        let safe = findings(LintFixtures.clean, makeInput())
        #expect(!safe.contains { $0.kind == .margin })
    }

    @Test("wholly off-canvas nodes report offCanvas with their node ID while partial overlap does not")
    func offCanvasNodes() {
        let result = findings(LintFixtures.offCanvas, makeInput())
        expectBilingualLintFindings(result)
        let ids = Set(result.filter { $0.kind == .offCanvas }.compactMap(\.nodeID))
        #expect(ids == ["ghost", "ghost-oval"])

        let partial = LintFixtures.scene(nodes: [LintFixtures.rect("edge", x: -0.1, y: 0.5, w: 0.5, h: 0.2)])
        #expect(!findings(partial, makeInput()).contains { $0.kind == .offCanvas && $0.nodeID == "edge" })
    }

    @Test("a non-background node covering more than 25% of a text box reports heavy overlap")
    func heavyOverlap() {
        let result = findings(LintFixtures.heavyOverlap, makeInput())
        expectBilingualLintFindings(result)
        #expect(result.contains { $0.kind == .overlap && $0.nodeID == "title" })

        let clear = LintFixtures.scene(nodes: [
            LintFixtures.text("title"),
            LintFixtures.rect("corner", x: 0.05, y: 0.05, w: 0.1, h: 0.1),
        ])
        #expect(!findings(clear, makeInput()).contains { $0.kind == .overlap })
    }

    @Test("a large foreground node over the hero product or an image reports object overlap")
    func objectOverlap() throws {
        let review = try SceneReferenceFixtures.scene("review")
        let hero = SceneNode(id: "hero", kind: .character, x: 0.26, y: 0.16, size: 0.48,
                             ref: "mira", pose: "point", expression: "happy")
        let covered = SceneV1(style: review.style, palette: review.palette,
                              background: review.background, lowres: review.lowres,
                              nodes: review.nodes + [hero], camera: review.camera,
                              effects: review.effects)
        let text = try SceneReferenceFixtures.slotTextInput()
        let input = SceneLint.Input(productName: text.productName, lines: text.lines, facts: text.facts)
        let productFindings = findings(covered, input)
        expectBilingualLintFindings(productFindings)
        #expect(productFindings.contains { $0.kind == .overlap && $0.nodeID == "hero" })

        let admitted = try admittedLintImage(try fixturePhoto(.png))
        let image = SceneNode(id: "photo", kind: .image, x: 0.2, y: 0.2, w: 0.4, h: 0.4,
                              assetDigest: admitted.asset.digest)
        let occluder = SceneNode(id: "panel", kind: .rect, x: 0.25, y: 0.25, w: 0.3, h: 0.3,
                                 fill: "#000000")
        let imageScene = SceneV1(style: .flat, nodes: [image, occluder])
        let imageFindings = findings(imageScene, makeInput(images: [admitted.asset.digest: admitted.info]))
        expectBilingualLintFindings(imageFindings)
        #expect(imageFindings.contains { $0.kind == .overlap && $0.nodeID == "panel" })
    }

    @Test("transparent, zero-opacity, empty and disjoint shapes do not count as cover")
    func invisibleCoverageNegatives() {
        let image = SceneNode(id: "photo", kind: .image, x: 0.2, y: 0.2, w: 0.4, h: 0.4,
                              assetDigest: "sha256:" + String(repeating: "0", count: 64))
        let clearRect = SceneNode(id: "veil", kind: .rect, x: 0.2, y: 0.2, w: 0.4, h: 0.4,
                                  fill: "#00000000")
        let emptyRect = SceneNode(id: "empty", kind: .rect, x: 0.2, y: 0.2, w: 0.4, h: 0.4)
        let faded = SceneNode(id: "fade", kind: .rect, anim: [
            SceneAnimationTrack(prop: "opacity", keys: [
                SceneAnimationKey(t: 0, value: .number(0)),
                SceneAnimationKey(t: 1, value: .number(0)),
            ], ease: .linear),
        ], x: 0.2, y: 0.2, w: 0.4, h: 0.4, fill: "#000000")
        let transparentFindings = findings(SceneV1(style: .flat, nodes: [image, clearRect, emptyRect, faded]), makeInput())
        expectBilingualLintFindings(transparentFindings)
        #expect(!transparentFindings.contains { $0.kind == .overlap })

        let left = LintFixtures.rect("left", x: 0, y: 0, w: 0.09, h: 0.2, fill: "#FFFFFF")
        let middle = LintFixtures.rect("middle", x: 0.41, y: 0, w: 0.09, h: 0.2, fill: "#FFFFFF")
        let right = LintFixtures.rect("right", x: 0.81, y: 0, w: 0.09, h: 0.2, fill: "#FFFFFF")
        let inGap = SceneNode(id: "hero", kind: .character, x: 0.1, y: 0, size: 0.3,
                              ref: "mira", pose: "idle", expression: "neutral")
        let gaps = SceneV1(style: .flat, nodes: [left, middle, right, inGap])
        let gapFindings = findings(gaps, makeInput())
        expectBilingualLintFindings(gapFindings)
        #expect(!gapFindings.contains { $0.kind == .overlap })
    }

    @Test("an opaque non-character foreground shape over a character reports object overlap")
    func opaqueShapeOverCharacter() {
        let character = SceneNode(id: "juno", kind: .character, x: 0.2, y: 0.2, size: 0.3,
                                  ref: "mira", pose: "idle", expression: "neutral")
        let panel = SceneNode(id: "panel", kind: .rect, x: 0.2, y: 0.2, w: 0.3, h: 0.225,
                              fill: "#112233")
        let result = findings(SceneV1(style: .flat, nodes: [character, panel]), makeInput())
        expectBilingualLintFindings(result)
        #expect(result.contains { $0.kind == .overlap && $0.nodeID == "panel" })
    }

    @Test("an opaque image occludes text and a character like visible pixels")
    func opaqueImageOverTextAndCharacter() throws {
        let admitted = try admittedLintImage(try fixturePhoto(.png))
        let input = makeInput(images: [admitted.asset.digest: admitted.info])
        let image = SceneNode(id: "photo", kind: .image, x: 0.2, y: 0.2, w: 0.6, h: 0.6,
                              assetDigest: admitted.asset.digest)
        let title = LintFixtures.text("title")
        let titleScene = SceneV1(style: .review, nodes: [title, image])
        let titleFindings = findings(titleScene, input)
        expectBilingualLintFindings(titleFindings)
        #expect(titleFindings.contains { $0.kind == .overlap && $0.nodeID == "title" })

        let back = SceneNode(id: "juno", kind: .character, x: 0.2, y: 0.2, size: 0.3,
                             ref: "mira", pose: "idle", expression: "neutral")
        let characterScene = SceneV1(style: .flat, nodes: [back, image])
        let characterFindings = findings(characterScene, input)
        expectBilingualLintFindings(characterFindings)
        #expect(characterFindings.contains { $0.kind == .overlap && $0.nodeID == "photo" })
    }

    @Test("an opaque rect over the flat chef figure group reports object overlap")
    func opaqueRectOverFigureGroup() throws {
        let flat = try SceneReferenceFixtures.scene("flat")
        let block = LintFixtures.rect("block", x: 0.1, y: 0.1, w: 0.6, h: 0.6, fill: "#000000")
        let covered = SceneV1(style: flat.style, palette: flat.palette,
                              background: flat.background, lowres: flat.lowres,
                              nodes: flat.nodes + [block], camera: flat.camera, effects: flat.effects)
        let result = findings(covered, makeInput())
        expectBilingualLintFindings(result)
        #expect(result.contains { $0.kind == .overlap && $0.nodeID == "block" })
    }

    @Test("a contain image target measures only its drawn letterboxed rect")
    func containImageTargetMeasuresDrawnRect() throws {
        let bytes = try fixturePhoto(.png, width: 160, height: 90)
        let admitted = try admittedLintImage(bytes)
        let infos = SceneLint.imageInfos(assets: [admitted.asset], media: [admitted.asset.digest: bytes])
        let input = makeInput(images: infos)
        let image = SceneNode(id: "photo", kind: .image, x: 0.4, y: 0.1, w: 0.2, h: 0.8,
                              assetDigest: admitted.asset.digest, fit: .contain)
        let above = LintFixtures.rect("above", x: 0.4, y: 0.1, w: 0.2, h: 0.3, fill: "#000000")
        let aboveFindings = findings(SceneV1(style: .flat, nodes: [image, above]), input)
        expectBilingualLintFindings(aboveFindings)
        #expect(!aboveFindings.contains { $0.kind == .overlap })

        let band = LintFixtures.rect("band", x: 0.4, y: 0.4, w: 0.2, h: 0.2, fill: "#000000")
        let bandFindings = findings(SceneV1(style: .flat, nodes: [image, band]), input)
        expectBilingualLintFindings(bandFindings)
        #expect(bandFindings.contains { $0.kind == .overlap && $0.nodeID == "band" })
    }

    @Test("an empty transparent image does not count as cover or target")
    func transparentImageCoverage() {
        let digest = "sha256:" + String(repeating: "0", count: 64)
        let clear = SceneLint.ImageInfo(pixelWidth: 20, pixelHeight: 12,
                                        alphaMask: .init(width: 2, height: 2, values: [0, 0, 0, 0]))
        let input = makeInput(images: [digest: clear])
        let image = SceneNode(id: "photo", kind: .image, x: 0.2, y: 0.2, w: 0.4, h: 0.4,
                              assetDigest: digest)
        let rect = LintFixtures.rect("panel", x: 0.2, y: 0.2, w: 0.4, h: 0.4, fill: "#000000")
        #expect(!findings(SceneV1(style: .flat, nodes: [image, rect]), input)
            .contains { $0.kind == .overlap })
        #expect(!findings(SceneV1(style: .review, nodes: [LintFixtures.text("title"), image]), input)
            .contains { $0.kind == .overlap })
    }

    @Test("a host character over the flat chef figure group reports object overlap")
    func characterOverFigureGroup() throws {
        let flat = try SceneReferenceFixtures.scene("flat")
        let hero = SceneNode(id: "hero", kind: .character, x: 0.26, y: 0.16, size: 0.48,
                             ref: "mira", pose: "point", expression: "happy")
        let covered = SceneV1(style: flat.style, palette: flat.palette,
                              background: flat.background, lowres: flat.lowres,
                              nodes: flat.nodes + [hero], camera: flat.camera, effects: flat.effects)
        let result = findings(covered, makeInput())
        expectBilingualLintFindings(result)
        #expect(result.contains { $0.kind == .overlap && $0.nodeID == "hero" })

        let safeHero = SceneNode(id: "hero", kind: .character, x: 0.62, y: 0.82, size: 0.18,
                                 ref: "mira", pose: "point", expression: "happy")
        let safe = SceneV1(style: flat.style, palette: flat.palette,
                           background: flat.background, lowres: flat.lowres,
                           nodes: flat.nodes + [safeHero], camera: flat.camera, effects: flat.effects)
        #expect(!findings(safe, makeInput()).contains { $0.kind == .overlap && $0.nodeID == "hero" })
    }

    @Test("a character covering another character reports object overlap")
    func characterOverCharacter() {
        let back = SceneNode(id: "back", kind: .character, x: 0.2, y: 0.2, size: 0.3,
                             ref: "mira", pose: "idle", expression: "neutral")
        let front = SceneNode(id: "front", kind: .character, x: 0.25, y: 0.25, size: 0.3,
                              ref: "mira", pose: "idle", expression: "neutral")
        let result = findings(SceneV1(style: .flat, nodes: [back, front]), makeInput())
        expectBilingualLintFindings(result)
        #expect(result.contains { $0.kind == .overlap && $0.nodeID == "front" })
    }

    @Test("all four reference scenes lint clean in both editions")
    func referenceScenesLintClean() throws {
        let text = try SceneReferenceFixtures.slotTextInput()
        let input = SceneLint.Input(productName: text.productName, lines: text.lines, facts: text.facts)
        for style in SceneReferenceFixtures.styles {
            let scene = try SceneReferenceFixtures.scene(style)
            let result = findings(scene, input)
            #expect(result.isEmpty, "\(style) findings: \(result)")
        }

        struct Placement: Decodable { let ref: String; let pose: String; let expression: String; let x: Double; let y: Double; let size: Double }
        struct Fixture: Decodable { let placements: [String: Placement] }
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf:
            SceneReferenceFixtures.mediaFixtureDirectory.appending(path: "character-styles.json")))
        for style in SceneReferenceFixtures.styles where style != "pixel" {
            let scene = try SceneReferenceFixtures.scene(style)
            let placement = try #require(fixture.placements[style])
            let hero = SceneNode(id: "hero", kind: .character, x: placement.x, y: placement.y,
                                 size: placement.size, ref: placement.ref, pose: placement.pose,
                                 expression: placement.expression)
            let evidence = SceneV1(style: scene.style, palette: scene.palette,
                                   background: scene.background, lowres: scene.lowres,
                                   nodes: scene.nodes + [hero], camera: scene.camera, effects: scene.effects)
            let result = findings(evidence, input)
            #expect(result.isEmpty, "\(style) evidence findings: \(result)")
        }
    }

    @Test("an empty shot reports empty with no node ID and a scene with visible nodes does not")
    func emptyShot() {
        let result = findings(LintFixtures.empty, makeInput())
        expectBilingualLintFindings(result)
        #expect(result.contains { $0.kind == .empty && $0.nodeID == nil })
        #expect(!findings(LintFixtures.clean, makeInput()).contains { $0.kind == .empty })
    }

    @Test("lint findings are deterministic and carry plain EN and VI text without a model call")
    func deterministicBilingualFindings() {
        let input = makeInput(productName: LocalizedText(en: LintFixtures.longEnglish,
                                                         vi: LintFixtures.longVietnamese))
        let first = findings(LintFixtures.heavyOverlap, input)
        let second = findings(LintFixtures.heavyOverlap, input)
        #expect(!first.isEmpty)
        #expect(first == second)
        expectBilingualLintFindings(first)
    }
}
