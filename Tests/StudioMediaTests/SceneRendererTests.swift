import CoreGraphics
import CoreText
import CryptoKit
import Foundation
import ImageIO
import StudioCore
@testable import StudioMedia
import Testing
import UniformTypeIdentifiers

@Suite("Scene renderer (T021, T025)")
struct SceneRendererTests {
    @Test("low-resolution render expands source pixels into sharp, square blocks",
          arguments: SceneLimits.allowedLowres)
    func nearestNeighbour(lowres: [Int]) throws {
        let scene = SceneV1(style: .pixel, lowres: lowres, nodes: [
            .init(id: "one-pixel", kind: .rect, x: 1 / Double(lowres[0]), y: 1 / Double(lowres[1]),
                  w: 1 / Double(lowres[0]), h: 1 / Double(lowres[1]), fill: "#FF0000"),
        ])
        let pixels = try Pixels(SceneRenderer.render(scene))
        let scale = 1080 / lowres[0]
        #expect(pixels.width == 1080)
        #expect(pixels.height == 1920)
        for y in 0..<(3 * scale) {
            for x in 0..<(3 * scale) {
                let red = (scale..<(2 * scale)).contains(x) && (scale..<(2 * scale)).contains(y)
                #expect(pixels[x, y] == (red ? 0xFF0000FF : 0x000000FF))
            }
        }
    }

    @Test("nodes paint in array order over a top-down gradient, with paths, outlines and alpha")
    func shapePaint() throws {
        let scene = SceneV1(style: .flat, palette: ["#FF0000", "#00FF0080"],
                            background: .init(top: "#FFFFFF", bottom: "#000000"), nodes: [
            .init(id: "rect", kind: .rect, x: 0.1, y: 0.1, w: 0.4, h: 0.3, radius: 0.05,
                  strokeW: 0.01, fill: "p0", stroke: "#0000FF"),
            .init(id: "ellipse", kind: .ellipse, cx: 0.35, cy: 0.25, rx: 0.1, ry: 0.1, fill: "p1"),
            .init(id: "poly", kind: .poly, pts: [.init(x: 0.1, y: 0.5), .init(x: 0.5, y: 0.5), .init(x: 0.1, y: 0.75)],
                  fill: "#FFFF00"),
            .init(id: "path", kind: .path, d: [
                .move(.init(x: 0.6, y: 0.5)), .line(.init(x: 0.9, y: 0.5)),
                .quad(.init(x: 0.98, y: 0.62), .init(x: 0.9, y: 0.75)),
                .curve(.init(x: 0.8, y: 0.8), .init(x: 0.6, y: 0.8), .init(x: 0.6, y: 0.75)), .close,
            ], fill: "#00FFFF"),
            .init(id: "gradient", kind: .gradient, x: 0.6, y: 0.1, w: 0.3, h: 0.3, top: "p0", bottom: "#0000FF"),
        ])
        let pixels = try Pixels(SceneRenderer.render(scene))
        #expect(pixels[20, 20] > 0xF0F0F0FF)
        #expect(pixels[20, 1899] < 0x101010FF)
        #expect(pixels[110, 194] != 0x0000FFFF) // rounded corner, not a square outline
        #expect(pixels[108, 380] == 0x0000FFFF)
        #expect(pixels[200, 380] == 0xFF0000FF)
        #expect(pixels[378, 480] == 0x7F8000FF)
        #expect(pixels[210, 1030] == 0xFFFF00FF)
        #expect(pixels[780, 1200] == 0x00FFFFFF)
        #expect(pixels[810, 193] > 0xF00000FF)
        #expect(pixels[810, 765] < 0x1000FFFF)
        #expect(pixels[1030, 193] < 0xF0F0F0FF) // gradient stays inside its bounds
    }

    @Test("caps are checked before drawing; cooperative cancellation discards the frame")
    func refusalAndCancellation() async throws {
        let rect = SceneNode(id: "box", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#FFFFFF")
        let invalid = SceneNode(id: "too-wide", kind: .path, strokeW: 0.051,
                                d: [.move(.init(x: 0, y: 0))], stroke: "#FFFFFF")
        var reached: [String] = []
        #expect(throws: SceneDecodeError(reason: .outOfRange, path: "nodes[1].strokeW")) {
            try SceneRenderer.render(.init(style: .flat, nodes: [rect, invalid])) { reached.append($0) }
        }
        let longPath = SceneNode(id: "long", kind: .path,
                                 d: [.move(.init(x: 0, y: 0))] + Array(repeating: .line(.init(x: 1, y: 1)), count: 64),
                                 stroke: "#FFFFFF")
        #expect(throws: SceneDecodeError(reason: .pathTooLong, path: "nodes[1].d")) {
            try SceneRenderer.render(.init(style: .flat, nodes: [rect, longPath])) { reached.append($0) }
        }
        #expect(reached.isEmpty)
        let second = SceneNode(id: "stop", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#000000")
        #expect(throws: CancellationError.self) {
            try SceneRenderer.render(.init(style: .flat, nodes: [rect, second])) { id in
                reached.append(id)
                if id == second.id { throw CancellationError() }
            }
        }
        #expect(reached == [rect.id, second.id])
        let cancelled = Task {
            try SceneRenderer.render(.init(style: .flat, nodes: [rect])) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await #expect(throws: CancellationError.self) { try await cancelled.value }
    }

    @Test("base renderer refuses unimplemented layers instead of silently omitting them")
    func unsupportedLayerRefuses() {
        let node = SceneNode(id: "title", kind: .text, x: 0.5, y: 0.5, slot: .productName, size: 0.05, color: "#FFFFFF")
        #expect(throws: SceneRenderer.Issue.unsupportedNode(.text)) {
            try SceneRenderer.render(.init(style: .review, nodes: [node]))
        }
    }

    @Test("four reference base passes return identical pixels and PNGs on ten draws",
          arguments: SceneReferenceFixtures.styles)
    func referencesRepeat(style: String) throws {
        let reference = try SceneReferenceFixtures.scene(style)
        let base = basePass(of: reference)
        let png = try verifyTenDraws { try SceneRenderer.render(base) }
        if let directory = ProcessInfo.processInfo.environment["CAMSTUDIO_T021_EVIDENCE_DIR"] {
            try png.write(to: URL(fileURLWithPath: directory, isDirectory: true)
                .appendingPathComponent("\(style).png"), options: .atomic)
            let cost = SceneCost.estimate(reference)
            print("T021 \(style): full-scene estimate with R-03 margin \(cost.frameMillisecondsWithSafetyFactor) ms")
        }
    }

    @Test("concurrent reference paints retain the serial pixels, including antialiased edges")
    func concurrentReferencesMatch() async throws {
        let scenes = try SceneReferenceFixtures.styles.map { basePass(of: try SceneReferenceFixtures.scene($0)) }
        let serial = try scenes.map { SHA256.hash(data: try Pixels(SceneRenderer.render($0)).data) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in scenes.indices {
                let scene = scenes[index]
                let expected = serial[index]
                group.addTask {
                    for _ in 0..<40 {
                        let rendered = try SceneRenderer.render(scene)
                        #expect(SHA256.hash(data: try Pixels(rendered).data) == expected, "\(scene.style)")
                    }
                }
            }
            try await group.waitForAll()
        }
    }

    // T029: wire renderReferenceFixture to the full-scene entry point and remove the compilation
    // gate. Never project the fixture here. Remove the disabled trait after approval of full PNGs.
    @Test("full reference scenes match owner-approved PNG hashes and repeat ten times",
          .disabled("pending-owner-review; T029 must first render all layers"),
          arguments: SceneReferenceFixtures.styles)
    func fullReferenceGolden(style: String) throws {
        #if SCENE_FULL_REFERENCE
        let scene = try SceneReferenceFixtures.scene(style)
        let input = try SceneReferenceFixtures.slotTextInput()
        let png = try verifyTenDraws { try renderReferenceFixture(scene, input: input, language: .en, time: 0.5) }
        let file = SceneReferenceFixtures.mediaFixtureDirectory.appending(path: "approved-png-sha256.json")
        let goldens = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))
        let approvedHash = try #require(goldens[style])
        #expect(SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined() == approvedHash)
        #else
        Issue.record("Connect the full-scene renderer and record owner-approved goldens before enabling")
        #endif
    }

    // T026: wire to the production line-layout result (the complete shaped line and positioned
    // ink bounds before clipping) and remove this compilation gate. A shrunken but truncated line
    // must not pass. Text nodes remain in the original scene and use T020's bilingual slot inputs.
    @Test("reference text fits in EN and VI without truncating its shaped line",
          .disabled("T026: production text layout pending"), arguments: [EditionLanguage.en, .vi])
    func referenceTextFits(language: EditionLanguage) throws {
        #if SCENE_TEXT
        let input = try SceneReferenceFixtures.slotTextInput()
        let scene = try SceneReferenceFixtures.scene("review")
        let canvas = CGRect(x: 0, y: 0, width: 1080, height: 1920)
        let textNodes = scene.nodes.filter { $0.kind == .text }
        try #require(!textNodes.isEmpty)
        for node in textNodes {
            let slot = try #require(node.slot)
            let text: String? = switch slot {
            case .productName: input.productName[language]
            case let .line(id): input.lines[id]?[language]
            case let .fact(id): input.facts[id]?[language]
            case let .label(name): SceneLabels.text(for: name, language: language)
            }
            let expected = try #require(text)
            let layout = try SceneText.layout(expected, for: node, canvas: canvas)
            #expect(CTLineGetStringRange(layout.line).length == expected.utf16.count, "\(language) \(node.id)")
            #expect(!layout.inkBounds.isEmpty && canvas.contains(layout.inkBounds), "\(language) \(node.id)")
            let runs = try #require(CTLineGetGlyphRuns(layout.line) as? [CTRun])
            for run in runs {
                let count = CTRunGetGlyphCount(run)
                var glyphs = [CGGlyph](repeating: 0, count: count)
                CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
                #expect(!glyphs.contains(0), "missing glyph in \(language) \(node.id)")
            }
        }
        #else
        Issue.record("Connect the production text layout before enabling")
        #endif
    }

    private func verifyTenDraws(_ render: () throws -> CGImage) throws -> Data {
        let first = try render()
        let png = try encodePNG(first)
        let pixels = try Pixels(first)
        #expect(pixels.width == 1080)
        #expect(pixels.height == 1920)
        let drawHash = SHA256.hash(data: pixels.data)
        let pngHash = SHA256.hash(data: png)
        for _ in 1..<10 {
            let draw = try render()
            #expect(SHA256.hash(data: try Pixels(draw).data) == drawHash)
            #expect(SHA256.hash(data: try encodePNG(draw)) == pngHash)
        }
        return png
    }

    // T025 evidence is the static shape pass of the Core fixtures, not a substitute for the full
    // scene test below. No modified scene JSON is written. Narrow the legacy over-cap outlines for
    // review only; production drawing must refuse them rather than silently altering media.
    private func basePass(of scene: SceneV1) -> SceneV1 {
        let nodes: [SceneNode] = scene.nodes.compactMap { node in
            switch node.kind {
            case .rect, .ellipse, .poly, .path, .gradient:
                return .init(id: node.id, kind: node.kind, depth: node.depth, x: node.x, y: node.y, w: node.w, h: node.h,
                             cx: node.cx, cy: node.cy, rx: node.rx, ry: node.ry, radius: node.radius,
                             strokeW: node.strokeW.map { min($0, SceneLimits.maxStrokeWidth) },
                             pts: node.pts, d: node.d, fill: node.fill, stroke: node.stroke, top: node.top, bottom: node.bottom)
            case .text, .image, .pixelGrid, .particles, .character:
                return nil
            }
        }
        return .init(style: scene.style, palette: scene.palette, background: scene.background, lowres: scene.lowres, nodes: nodes)
    }

    private func encodePNG(_ image: CGImage) throws -> Data {
        let bytes = NSMutableData()
        let encoder = try #require(CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(encoder, image, nil)
        try #require(CGImageDestinationFinalize(encoder))
        return bytes as Data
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
