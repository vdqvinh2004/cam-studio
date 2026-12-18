import CoreGraphics
import CoreText
import CryptoKit
import Foundation
import ImageIO
import StudioCore
@testable import StudioMedia
import Testing
import UniformTypeIdentifiers

// T060 (002-scene-dsl): draw the `character` node through the host-v1 rig in all four styles
// using the approved definition only (FR-016). Character nodes never override traits.
private enum SceneCharacterFixture {
    struct Placement: Decodable {
        let ref: String
        let pose: String
        let expression: String
        let x: Double
        let y: Double
        let size: Double
    }

    struct Fixture: Decodable {
        let definition: CharacterDefinition
        let placements: [String: Placement]
    }

    static let styles = ["pixel", "flat", "motion", "review"]

    static func load() throws -> Fixture {
        let url = SceneReferenceFixtures.mediaFixtureDirectory.appending(path: "character-styles.json")
        return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    static func node(_ placement: Placement, id: String = "hero") -> SceneNode {
        SceneNode(id: id, kind: .character, x: placement.x, y: placement.y, size: placement.size,
                  ref: placement.ref, pose: placement.pose, expression: placement.expression)
    }

    /// Reference style background, palette and low resolution with the character node added.
    static func scene(style: String, fixture: Fixture) throws -> SceneV1 {
        let placement = try #require(fixture.placements[style])
        let reference = try SceneReferenceFixtures.scene(style)
        return SceneV1(style: reference.style, palette: reference.palette, background: reference.background,
                       lowres: reference.lowres, nodes: [node(placement)])
    }

    static func blankScene(style: String) throws -> SceneV1 {
        let reference = try SceneReferenceFixtures.scene(style)
        return SceneV1(style: reference.style, palette: reference.palette, background: reference.background,
                       lowres: reference.lowres,
                       nodes: [SceneNode(id: "blank", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#00000000")])
    }
}

@Suite("Character node rendering (T060)")
struct SceneCharacterRendererTests {
    @Test("fixture defines one approved host-v1 character used in all four styles")
    func fixtureCoversStylesAndApprovedChoices() throws {
        let fixture = try SceneCharacterFixture.load()
        try fixture.definition.validate()
        #expect(fixture.definition.base == CharacterBase.host.id)
        #expect(Set(fixture.placements.keys) == Set(SceneCharacterFixture.styles))
        for style in SceneCharacterFixture.styles {
            let placement = try #require(fixture.placements[style])
            #expect(placement.ref == fixture.definition.name)
            #expect(fixture.definition.poses.contains(placement.pose))
            #expect(fixture.definition.expressions.contains(placement.expression))
        }
    }

    @Test("each style draws the host at its position and size deterministically",
          arguments: SceneCharacterFixture.styles)
    func rendersCharacterInEveryStyle(style: String) throws {
        let fixture = try SceneCharacterFixture.load()
        let placement = try #require(fixture.placements[style])
        let scene = try SceneCharacterFixture.scene(style: style, fixture: fixture)
        let definition = fixture.definition
        let first = try SceneRenderer.render(scene, characters: [definition.name: definition])
        let pixels = try Pixels(first)
        let blank = try Pixels(SceneRenderer.render(try SceneCharacterFixture.blankScene(style: style)))

        var changed = 0
        var minX = pixels.width, minY = pixels.height, maxX = -1, maxY = -1
        var hasTopColor = false
        let top = 0x55437DFF
        for y in 0..<pixels.height {
            for x in 0..<pixels.width where pixels[x, y] != blank[x, y] {
                changed += 1
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
                if pixels[x, y] == top { hasTopColor = true }
            }
        }
        #expect(changed > 2_000, "character visible in \(style)")
        #expect(hasTopColor, "definition palette applied in \(style)")
        let boxWidth = CGFloat(placement.size) * CGFloat(SceneRenderer.width)
        let box = CGRect(x: CGFloat(placement.x) * CGFloat(SceneRenderer.width),
                         y: CGFloat(placement.y) * CGFloat(SceneRenderer.height),
                         width: boxWidth, height: boxWidth * 320 / 240)
            .insetBy(dx: -20, dy: -20)
        #expect(box.contains(CGPoint(x: minX, y: minY)), "top/left in bounds for \(style)")
        #expect(box.contains(CGPoint(x: maxX, y: maxY)), "bottom/right in bounds for \(style)")

        for _ in 0..<2 {
            let again = try Pixels(SceneRenderer.render(scene, characters: [definition.name: definition]))
            #expect(again.data == pixels.data, "repeat draw differs for \(style)")
        }
    }

    @Test("unknown character, pose or expression is refused before drawing")
    func refusesUnknownCharacterChoices() throws {
        let fixture = try SceneCharacterFixture.load()
        let scene = try SceneCharacterFixture.scene(style: "flat", fixture: fixture)
        var reached: [String] = []
        #expect(throws: SceneDecodeError(reason: .badReference, path: "nodes[0].ref")) {
            try SceneRenderer.render(scene) { reached.append($0) }
        }
        #expect(reached.isEmpty)

        var limited = fixture.definition
        limited = CharacterDefinition(name: limited.name, base: limited.base, proportions: limited.proportions,
                                      palette: limited.palette, outfit: limited.outfit,
                                      poses: ["idle"], expressions: ["happy"])
        let definition = limited
        let basePlacement = try #require(fixture.placements["flat"])
        let unknownPose = SceneCharacterFixture.node(SceneCharacterFixture.Placement(
            ref: definition.name, pose: "point", expression: "happy", x: basePlacement.x,
            y: basePlacement.y, size: basePlacement.size))
        let unknownExpression = SceneCharacterFixture.node(SceneCharacterFixture.Placement(
            ref: definition.name, pose: "idle", expression: "neutral", x: basePlacement.x,
            y: basePlacement.y, size: basePlacement.size))
        #expect(throws: SceneDecodeError(reason: .badReference, path: "nodes[0].pose")) {
            try SceneRenderer.render(SceneV1(style: .flat, nodes: [unknownPose]),
                                     characters: [definition.name: definition])
        }
        #expect(throws: SceneDecodeError(reason: .badReference, path: "nodes[0].expression")) {
            try SceneRenderer.render(SceneV1(style: .flat, nodes: [unknownExpression]),
                                     characters: [definition.name: definition])
        }
    }

    @Test("every approved pose and expression draws differently through the renderer")
    func catalogDrawsThroughRenderer() throws {
        let fixture = try SceneCharacterFixture.load()
        let definition = fixture.definition
        let base = try #require(fixture.placements["flat"])
        func imageHash(pose: String, expression: String) throws -> Data {
            let node = SceneCharacterFixture.node(SceneCharacterFixture.Placement(
                ref: definition.name, pose: pose, expression: expression, x: base.x, y: base.y, size: base.size))
            let scene = SceneV1(style: .flat, nodes: [node])
            let pixels = try Pixels(SceneRenderer.render(scene, characters: [definition.name: definition]))
            return Data(SHA256.hash(data: pixels.data))
        }
        let poses = try definition.poses.map {
            try imageHash(pose: $0, expression: definition.expressions[0])
        }
        for i in poses.indices {
            for j in poses.indices where j > i { #expect(poses[i] != poses[j]) }
        }
        let expressions = try definition.expressions.map {
            try imageHash(pose: definition.poses[1], expression: $0)
        }
        for i in expressions.indices {
            for j in expressions.indices where j > i { #expect(expressions[i] != expressions[j]) }
        }
    }

    @Test("draw the four-style character contact sheet for owner review")
    func contactSheet() throws {
        guard let evidence = ProcessInfo.processInfo.environment["CAMSTUDIO_T060_EVIDENCE_DIR"] else { return }
        let fixture = try SceneCharacterFixture.load()
        let definition = fixture.definition
        let panelWidth = 540, panelHeight = 960
        let sheetWidth = panelWidth * 2, sheetHeight = panelHeight * 2
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: sheetWidth, height: sheetHeight,
                                             bitsPerComponent: 8, bytesPerRow: sheetWidth * 4, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0.07, green: 0.07, blue: 0.09, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: sheetWidth, height: sheetHeight))
        for (index, style) in SceneCharacterFixture.styles.enumerated() {
            let scene = try SceneCharacterFixture.scene(style: style, fixture: fixture)
            let frame = try SceneRenderer.render(scene, characters: [definition.name: definition])
            let column = index % 2
            let rowFromTop = index / 2
            let x = CGFloat(column * panelWidth)
            let y = CGFloat(sheetHeight - (rowFromTop + 1) * panelHeight)
            let panel = CGRect(x: x, y: y, width: CGFloat(panelWidth), height: CGFloat(panelHeight))
            context.saveGState()
            context.clip(to: panel)
            context.draw(frame, in: panel)
            context.restoreGState()
            context.setStrokeColor(red: 0.85, green: 0.85, blue: 0.9, alpha: 0.25)
            context.setLineWidth(3)
            context.stroke(panel)

            let pill = CGRect(x: x + 18, y: y + CGFloat(panelHeight) - 76, width: 188, height: 54)
            let pillPath = CGPath(roundedRect: pill, cornerWidth: 14, cornerHeight: 14, transform: nil)
            context.addPath(pillPath)
            context.setFillColor(red: 0.05, green: 0.05, blue: 0.08, alpha: 0.78)
            context.fillPath()
            let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 34, nil)
            let text = NSAttributedString(string: style.capitalized, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
            ])
            let line = CTLineCreateWithAttributedString(text)
            context.textPosition = CGPoint(x: pill.minX + 20, y: pill.minY + 16)
            CTLineDraw(line, context)
        }
        let image = try #require(context.makeImage())
        let url = URL(fileURLWithPath: evidence, isDirectory: true).appendingPathComponent("T060-sheet.png")
        let output = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(output, image, nil)
        try #require(CGImageDestinationFinalize(output))
    }

    private struct Pixels {
        let width: Int
        let height: Int
        let bytesPerRow: Int
        let data: Data

        init(_ image: CGImage) throws {
            width = image.width
            height = image.height
            bytesPerRow = image.bytesPerRow
            data = try #require(image.dataProvider?.data as Data?)
            try #require(image.bitsPerPixel == 32)
            try #require(image.alphaInfo == .premultipliedLast)
            try #require(image.colorSpace?.name == CGColorSpace.sRGB)
        }

        subscript(x: Int, y: Int) -> UInt32 {
            let start = y * bytesPerRow + x * 4
            return data[start..<start + 4].reduce(0) { ($0 << 8) | UInt32($1) }
        }
    }
}
