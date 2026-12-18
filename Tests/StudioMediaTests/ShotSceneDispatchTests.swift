import CoreGraphics
import Foundation
import StudioCore
@testable import StudioMedia
import Testing

@Suite("Scene shot dispatch and motion (T029)")
struct ShotSceneDispatchTests {
    @Test("scene shots evaluate motion across frames and repeat byte-identically")
    func sceneShotMotionAndRepeat() throws {
        let scene = SceneV1(style: .motion, nodes: [
            .init(id: "box", kind: .rect, anim: [.init(prop: "x", keys: [
                .init(t: 0, value: .number(0.1)), .init(t: 1, value: .number(0.6)),
            ], ease: .linear)], x: 0.1, y: 0.4, w: 0.2, h: 0.2, fill: "#FF0000"),
        ], camera: [
            .init(t: 0, scale: 1, x: 0, y: 0, ease: .linear),
            .init(t: 1, scale: 1.2, x: 0.05, y: 0, ease: .linear),
        ])
        let shot = Shot(id: UUID(), range: .init(start: 10, end: 20),
                        visual: .init(template: .scene, palette: .neutral, layers: [.scene(scene)]))
        let prepared = try ShotRenderer.prepare(shot, productName: "Fixture", assets: [], mode: .photoAndNative)
        let first = try pixels(prepared.frame(at: 10))
        let repeatDraw = try pixels(prepared.frame(at: 10))
        let last = try pixels(prepared.frame(at: 19))
        #expect(first.data == repeatDraw.data)
        #expect(first.data != last.data)
        #expect(first.data == (try pixels(SceneRenderer.render(scene, time: 0))).data)
        #expect(last.data == (try pixels(SceneRenderer.render(scene, time: 1))).data)
        #expect(throws: ShotRenderer.Issue.invalidFrame) { try prepared.frame(at: 20) }
    }

    @Test("scene export draw path keeps canvas orientation and uses the chosen edition text")
    func sceneExportDrawPath() throws {
        let factID = UUID()
        let text = LocalizedText(en: "EN", vi: "VI")
        let scene = SceneV1(style: .review, nodes: [
            .init(id: "top", kind: .rect, x: 0.1, y: 0.1, w: 0.2, h: 0.1, fill: "#FF0000"),
            .init(id: "title", kind: .text, x: 0.5, y: 0.5, slot: .fact(factID.uuidString),
                  size: 0.08, color: "#FFFFFF", align: .center, weight: .bold),
        ])
        let shot = Shot(id: UUID(), range: .init(start: 0, end: 2),
                        visual: .init(template: .scene, palette: .neutral, layers: [.scene(scene)]))
        let facts = [factID.uuidString: text]
        let english = try ShotRenderer.prepare(shot, productName: "Fixture", assets: [], mode: .photoAndNative,
                                               language: .en, facts: facts)
        let vietnamese = try ShotRenderer.prepare(shot, productName: "Fixture", assets: [], mode: .photoAndNative,
                                                  language: .vi, facts: facts)
        let raw = try pixels(english.frame(at: 0))
        #expect(raw.width == ShotRenderer.width && raw.height == ShotRenderer.height)
        #expect(raw.red(200, 250) > 0xC0)
        #expect(raw.red(200, ShotRenderer.height - 250) < 0x20)
        #expect(try pixels(vietnamese.frame(at: 0)).data != raw.data)
        #expect(try pixels(english.frame(at: 0)).data == raw.data)

        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: ShotRenderer.width, height: ShotRenderer.height,
                                             bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        try english.draw(frame: 0, in: context)
        let drawn = try pixels(try #require(context.makeImage()))
        #expect(drawn.width == ShotRenderer.width && drawn.height == ShotRenderer.height)
        #expect(drawn.red(200, 250) > 0xC0)
        #expect(drawn.red(200, ShotRenderer.height - 250) < 0x20)
    }

    @Test("preparing a shot refuses invalid scene geometry and missing edition inputs")
    func preparationValidatesScene() throws {
        func prepare(_ node: SceneNode) throws -> ShotRenderer.Prepared {
            let scene = SceneV1(style: .flat, nodes: [node])
            let shot = Shot(id: UUID(), range: .init(start: 0, end: 4), visual: .init(
                template: .scene, palette: .neutral, layers: [.scene(scene)]))
            return try ShotRenderer.prepare(shot, productName: "Fixture", assets: [], mode: .photoAndNative)
        }
        #expect(throws: SceneDecodeError.self) {
            try prepare(.init(id: "invalid", kind: .rect, x: 0, y: 0, w: -1, h: 1, fill: "#FFFFFF"))
        }
        #expect(throws: SceneDecodeError.self) {
            try prepare(.init(id: "line", kind: .text, x: 0.5, y: 0.5, slot: .line("missing"),
                              size: 0.08, color: "#FFFFFF", align: .center, weight: .bold))
        }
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
        }

        func red(_ x: Int, _ y: Int) -> Int {
            Int(data[y * bytesPerRow + x * 4])
        }
    }

    private func pixels(_ image: CGImage) throws -> Pixels {
        try Pixels(image)
    }
}
