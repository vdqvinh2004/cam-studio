import CoreGraphics
import CoreImage
import CryptoKit
import Foundation
import ImageIO
import StudioCore
@testable import StudioMedia
import Testing
import UniformTypeIdentifiers

@Suite("Scene effects and tiled nodes (T027)")
struct SceneEffectsTests {
    @Test("pixelGrid fills mapped cells and leaves unmapped characters transparent")
    func pixelGridCells() throws {
        let scene = SceneV1(style: .flat, nodes: [
            .init(id: "grid", kind: .pixelGrid, x: 0, y: 0, w: 0.1,
                  rows: ["a.", ".b"], colors: ["a": "#FF0000", "b": "#0000FF"]),
        ])
        let pixels = try Pixels(SceneRenderer.render(scene))
        #expect(pixels[10, 10] == 0xFF0000FF)
        #expect(pixels[10, 70] == 0x000000FF)
        #expect(pixels[80, 80] == 0x0000FFFF)
    }

    @Test("native pixelGrid cells snap shared edges without painting into the next cell")
    func pixelGridSnappedCells() throws {
        let opaque = SceneV1(style: .flat, nodes: [
            .init(id: "grid", kind: .pixelGrid, x: 0, y: 0, w: 0.1,
                  rows: ["a."], colors: ["a": "#FF0000"]),
        ])
        let pixels = try Pixels(SceneRenderer.render(opaque))
        #expect(pixels[53, 10] == 0xFF0000FF)
        #expect(pixels[54, 10] == 0x000000FF)
        #expect(pixels[10, 54] == 0x000000FF)

        let translucent = SceneV1(style: .flat, nodes: [
            .init(id: "grid", kind: .pixelGrid, x: 0, y: 0, w: 0.1,
                  rows: ["aa"], colors: ["a": "#FF000080"]),
        ])
        let overlay = try Pixels(SceneRenderer.render(translucent))
        #expect(overlay[54, 10] == overlay[80, 10])
        #expect(overlay[53, 10] == overlay[10, 10])
        #expect(overlay[108, 10] == 0x000000FF)
    }

    @Test("seeded particles repeat identically and change with the seed")
    func seededParticles() throws {
        func scene(seed: Int) -> SceneV1 {
            SceneV1(style: .flat, nodes: [
                .init(id: "dust", kind: .particles, x: 0.1, y: 0.1, w: 0.8, h: 0.8,
                      size: 0.02, color: "#FFFFFF", preset: .scatter, seed: seed, count: 60),
            ])
        }
        let first = try Pixels(SceneRenderer.render(scene(seed: 7)))
        let repeatDraw = try Pixels(SceneRenderer.render(scene(seed: 7)))
        let otherSeed = try Pixels(SceneRenderer.render(scene(seed: 8)))
        #expect(first.data == repeatDraw.data)
        #expect(first.data != otherSeed.data)
        #expect(first.data.contains(where: { $0 != 0 }))
    }

    @Test("every effect changes the frame, repeats identically and matches software rendering")
    func effectAllowList() throws {
        let effects: [SceneEffect] = [
            SceneEffect(kind: .vignette, amount: 0.5),
            SceneEffect(kind: .bloom, amount: 0.5),
            SceneEffect(kind: .grain, amount: 0.5),
            SceneEffect(kind: .posterize, levels: 4),
            SceneEffect(kind: .scanlines, amount: 0.5),
        ]
        let baseScene = SceneV1(style: .flat, nodes: [
            .init(id: "bg", kind: .gradient, x: 0, y: 0, w: 1, h: 1, top: "#101010", bottom: "#F0F0F0"),
        ])
        let base = try SceneRenderer.render(baseScene)
        let basePixels = try Pixels(base)
        let software = CIContext(options: [.useSoftwareRenderer: true])
        for effect in effects {
            let scene = SceneV1(style: .flat, nodes: baseScene.nodes, effects: [effect])
            let first = try SceneRenderer.render(scene)
            let second = try SceneRenderer.render(scene)
            let pixels = try Pixels(first)
            let secondPixels = try Pixels(second)
            #expect(pixels.data == secondPixels.data, "\(effect.kind) did not repeat")
            #expect(pixels.data != basePixels.data, "\(effect.kind) changed nothing")
            let gpuEffect = try SceneEffects.apply([effect], to: base, context: CIContext())
            let softwareEffect = try SceneEffects.apply([effect], to: base, context: software)
            let gpuPixels = try Pixels(gpuEffect)
            let softwarePixels = try Pixels(softwareEffect)
            #expect(gpuPixels.data == softwarePixels.data, "\(effect.kind) GPU and software differ")
        }
    }

    @Test("combined nodes and effects give byte-identical draws")
    func combinedDeterminism() throws {
        let scene = SceneV1(style: .flat, nodes: [
            .init(id: "bg", kind: .gradient, x: 0, y: 0, w: 1, h: 1, top: "#102030", bottom: "#C0D0E0"),
            .init(id: "grid", kind: .pixelGrid, x: 0.1, y: 0.1, w: 0.2,
                  rows: ["ab", "ba"], colors: ["a": "#FF2040", "b": "#2040FF"]),
            .init(id: "dust", kind: .particles, x: 0.2, y: 0.3, w: 0.6, h: 0.5,
                  size: 0.02, color: "#FFFFFFAA", preset: .scatter, seed: 7, count: 40),
        ], effects: [
            SceneEffect(kind: .bloom, amount: 0.3),
            SceneEffect(kind: .vignette, amount: 0.4),
            SceneEffect(kind: .grain, amount: 0.1),
            SceneEffect(kind: .posterize, levels: 4),
            SceneEffect(kind: .scanlines, amount: 0.2),
        ])
        let first = try SceneRenderer.render(scene)
        let pixels = try Pixels(first)
        let png = try encodePNG(first)
        let drawHash = SHA256.hash(data: pixels.data)
        let pngHash = SHA256.hash(data: png)
        for _ in 1..<10 {
            let draw = try SceneRenderer.render(scene)
            let drawPixels = try Pixels(draw)
            let drawPNG = try encodePNG(draw)
            #expect(SHA256.hash(data: drawPixels.data) == drawHash)
            #expect(SHA256.hash(data: drawPNG) == pngHash)
        }
    }

    @Test("pooled overlays preserve byte boundaries and retain images across concurrent renders")
    func pooledOverlaysMatchSeparatePasses() async throws {
        let scene = SceneV1(style: .flat, background: .init(top: "#4C90E866", bottom: "#601010D0"), nodes: [
            .init(id: "clear", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#00000000"),
        ])
        let base = try SceneRenderer.render(scene)
        let effects: [SceneEffect] = [
            .init(kind: .scanlines, amount: 0.5), .init(kind: .grain, amount: 0.4),
            .init(kind: .scanlines, amount: 0.1), .init(kind: .bloom, amount: 0.4),
            .init(kind: .grain, amount: 0.03),
        ]
        let sources = try [SceneEffects.defaultContext, CIContext(options: [.useSoftwareRenderer: true])].map { context in
            let frame = try effects.reduce(base) { try SceneEffects.apply([$1], to: $0, context: context) }
            let expected = SHA256.hash(data: try Pixels(frame).data)
            let batch = try SceneEffects.apply(effects, to: base, context: context)
            #expect(SHA256.hash(data: try Pixels(batch).data) == expected)
            return (context, batch, expected)
        }
        #expect(sources[0].2 == sources[1].2)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for lane in 0..<4 {
                group.addTask {
                    let (context, retained, expected) = sources[lane % sources.count]
                    for _ in 0..<3 {
                        try autoreleasepool {
                            let redraw = try SceneEffects.apply(effects, to: base, context: context)
                            let different = try SceneEffects.apply([.init(kind: .scanlines, amount: 0.8)],
                                                                   to: base, context: context)
                            #expect(SHA256.hash(data: try Pixels(different).data) != expected)
                            #expect(SHA256.hash(data: try Pixels(redraw).data) == expected)
                            #expect(SHA256.hash(data: try Pixels(retained).data) == expected)
                        }
                    }
                }
            }
            try await group.waitForAll()
        }
        var checkpoints = 0
        #expect(throws: CancellationError.self) {
            try SceneEffects.apply(effects, to: base) {
                checkpoints += 1
                if checkpoints == 2 { throw CancellationError() }
            }
        }
        #expect(checkpoints == 2)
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
