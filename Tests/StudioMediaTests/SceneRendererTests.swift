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

    @Test("effect checkpoints run before each effect")
    func effectCheckpoints() throws {
        let scene = SceneV1(style: .flat, nodes: [
            .init(id: "box", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#FFFFFF"),
        ], effects: [.init(kind: .grain, amount: 0.3), .init(kind: .vignette, amount: 0.3)])
        var reached: [String] = []
        _ = try SceneRenderer.render(scene, beforeEffect: { reached.append($0) })
        #expect(reached == ["grain", "vignette"])
    }

    @Test("palette colour tracks blend rendered pixels instead of snapping")
    func paletteColourTrackBlends() throws {
        let scene = SceneV1(style: .motion, palette: ["#FF000000", "#0000FF"],
                            background: .init(top: "#000000", bottom: "#000000"), nodes: [
            .init(id: "card", kind: .rect, anim: [
                .init(prop: "fill", keys: [
                    .init(t: 0, value: .color("p0")),
                    .init(t: 1, value: .color("p1")),
                ], ease: .linear),
            ], x: 0, y: 0, w: 1, h: 1, fill: "p0"),
        ])
        let start = try Pixels(SceneRenderer.render(scene, time: 0))
        let quarter = try Pixels(SceneRenderer.render(scene, time: 0.25))
        let half = try Pixels(SceneRenderer.render(scene, time: 0.5))
        let threeQuarter = try Pixels(SceneRenderer.render(scene, time: 0.75))
        let end = try Pixels(SceneRenderer.render(scene, time: 1))
        #expect(start[540, 960] == 0x000000FF)
        #expect(end[540, 960] == 0x0000FFFF)
        let q = channels(quarter[540, 960])
        let h = channels(half[540, 960])
        let t = channels(threeQuarter[540, 960])
        #expect(q.r > q.b && q.b > 0, "quarter did not blend: \(String(quarter[540, 960], radix: 16))")
        #expect(h.r == h.b && h.r > 0, "half did not blend: \(String(half[540, 960], radix: 16))")
        #expect(t.b > t.r && t.r > 0, "three-quarter did not blend: \(String(threeQuarter[540, 960], radix: 16))")
        #expect(quarter[540, 960] != end[540, 960])
        #expect(half[540, 960] != end[540, 960])
        #expect(threeQuarter[540, 960] != end[540, 960])
    }

    @Test("animation props with no rendered geometry are refused by the renderer")
    func unsupportedAnimationPropsRefused() {
        let positionTrack = SceneAnimationTrack(prop: "position", keys: [
            .init(t: 0, value: .number(0.2)), .init(t: 1, value: .number(0.8)),
        ])
        let rect = SceneNode(id: "card", kind: .rect, anim: [positionTrack], x: 0, y: 0, w: 1, h: 1, fill: "#FFFFFF")
        #expect(throws: SceneDecodeError(reason: .badKeyframe, path: "nodes[0].anim[0].prop")) {
            try SceneRenderer.render(SceneV1(style: .motion, nodes: [rect]))
        }
        let sizeTrack = SceneAnimationTrack(prop: "size", keys: [
            .init(t: 0, value: .number(0.2)), .init(t: 1, value: .number(1.0)),
        ])
        let poly = SceneNode(id: "shape", kind: .poly, anim: [sizeTrack],
                             pts: [.init(x: 0, y: 0), .init(x: 0.2, y: 0), .init(x: 0, y: 0.2)], fill: "#FFFFFF")
        #expect(throws: SceneDecodeError(reason: .badKeyframe, path: "nodes[0].anim[0].prop")) {
            try SceneRenderer.render(SceneV1(style: .motion, nodes: [poly]))
        }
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

    @Test("full reference scenes render all layers and repeat ten times",
          arguments: SceneReferenceFixtures.styles)
    func fullReferencesRepeat(style: String) throws {
        let scene = try SceneReferenceFixtures.scene(style)
        let text = try SceneReferenceFixtures.slotTextInput()
        let input = SceneText.Input(productName: text.productName, lines: text.lines, facts: text.facts)
        _ = try verifyTenDraws { try SceneRenderer.render(scene, input: input, language: .en, time: 0.5) }
    }

    @Test("owner-approved final reference PNGs match pinned SHA-256 hashes")
    func fullReferenceGolden() throws {
        let approved = try SceneFinalFrames.approvedHashes()
        let frames = try SceneFinalFrames.render()
        #expect(Set(frames.map(\.name)) == Set(approved.keys))
        for frame in frames {
            let expected = try #require(approved[frame.name], "missing approved hash for \(frame.name).png")
            let actual = SceneFinalFrames.sha256Hex(frame.png)
            #expect(actual == expected,
                    "Reference \(frame.name).png: rendered SHA-256 \(actual) does not match owner-approved \(expected)")
        }
    }

    // T026: wire to the production line-layout result (the complete shaped line and positioned
    // ink bounds before clipping) and remove this compilation gate. A shrunken but truncated line
    // must not pass. Text nodes remain in the original scene and use T020's bilingual slot inputs.
    @Test("reference text fits in EN and VI without truncating its shaped line",
          arguments: [EditionLanguage.en, .vi])
    func referenceTextFits(language: EditionLanguage) throws {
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

    // T025 evidence projects the Core fixtures to static shapes, not a substitute for the full-scene
    // test. Preserve supported geometry and paint exactly; no modified scene JSON is written.
    private func basePass(of scene: SceneV1) -> SceneV1 {
        let nodes: [SceneNode] = scene.nodes.compactMap { node in
            switch node.kind {
            case .rect, .ellipse, .poly, .path, .gradient:
                guard !node.anim.isEmpty else { return node }
                return .init(id: node.id, kind: node.kind, depth: node.depth, x: node.x, y: node.y, w: node.w, h: node.h,
                             cx: node.cx, cy: node.cy, rx: node.rx, ry: node.ry, radius: node.radius, strokeW: node.strokeW,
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

    private func channels(_ pixel: UInt32) -> (r: Int, g: Int, b: Int, a: Int) {
        (Int((pixel >> 24) & 0xFF), Int((pixel >> 16) & 0xFF), Int((pixel >> 8) & 0xFF), Int(pixel & 0xFF))
    }
}
