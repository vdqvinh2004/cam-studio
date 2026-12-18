import CoreGraphics
import CoreVideo
import Foundation
import StudioCore
@testable import StudioMedia
import Testing

@Suite("Scene export look-ahead")
struct SceneExportLookAheadTests {
    @Test("pooled frames stay in order across shots under partial and full pool pressure")
    func sceneBatchOrder() async throws {
        func shot(start: Int, end: Int, color: String) -> Shot {
            let scene = SceneV1(style: .flat, nodes: [
                .init(id: "color", kind: .rect, anim: [.init(prop: "opacity", keys: [
                    .init(t: 0, value: .number(1)), .init(t: 1, value: .number(1)),
                ])], x: 0, y: 0, w: 1, h: 1, fill: color),
            ])
            return Shot(id: UUID(), range: .init(start: start, end: end), visual: .init(
                template: .scene, palette: .neutral, layers: [.scene(scene)]))
        }
        let source = try PortraitMovie.FrameSource([
            shot(start: 3, end: 5, color: "#FF0000"), shot(start: 5, end: 8, color: "#0000FF"),
        ], productName: "Test", assets: [], mode: .photoAndNative, in: FileManager.default.temporaryDirectory)
        let pool = try Self.makePool()
        var occupied: [CVReadOnlyPixelBuffer] = []
        for _ in 0..<16 { occupied.append(CVReadOnlyPixelBuffer(try pool.makeMutablePixelBuffer())) }
        await #expect(throws: CVError.wouldExceedAllocationThreshold) { try await source.frame(in: pool) }
        occupied.removeLast()
        func channels(_ frame: CVReadOnlyPixelBuffer) throws -> [UInt8] {
            try frame.accessUnsafeRawPlaneBytes { planes in
                let bytes = try #require(planes.first?.bytes)
                return Array(bytes.prefix(3)) // BGRA, ignoring the unused alpha byte
            }
        }
        #expect(try await channels(source.frame(in: pool)) == [0, 0, 255])
        occupied.removeAll()
        #expect(try await channels(source.frame(in: pool)) == [0, 0, 255])
        for _ in 0..<3 { #expect(try await channels(source.frame(in: pool)) == [255, 0, 0]) }
        await #expect(throws: ReviewExport.Issue.encodeFailed) { try await source.frame(in: pool) }
    }

    @Test("only opaque stills can reuse the converted writer buffer", arguments: [true, false])
    func staticSceneBufferReuse(opaque: Bool) async throws {
        let color = opaque ? "#2A1840" : "#2A184077"
        let scene = SceneV1(style: .flat, background: .init(top: color, bottom: color), nodes: [
            .init(id: "clear", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#00000000"),
        ])
        let shot = Shot(id: UUID(), range: .init(start: 0, end: 2), visual: .init(
            template: .scene, palette: .neutral, layers: [.scene(scene)], grade: .brighter))
        let source = try PortraitMovie.FrameSource([shot], productName: "Test", assets: [], mode: .photoAndNative,
                                                   in: FileManager.default.temporaryDirectory)
        let pool = try Self.makePool()
        var occupied: [CVReadOnlyPixelBuffer] = []
        for _ in 0..<15 { occupied.append(CVReadOnlyPixelBuffer(try pool.makeMutablePixelBuffer())) }
        let first = try await source.frame(in: pool)
        if opaque {
            let second = try await source.frame(in: pool)
            let bytes = first.accessUnsafeRawPlaneBytes { Array($0[0].bytes.prefix(3)) }
            #expect(second.accessUnsafeRawPlaneBytes { Array($0[0].bytes.prefix(3)) } == bytes)
        } else {
            await #expect(throws: CVError.wouldExceedAllocationThreshold) { try await source.frame(in: pool) }
        }
        withExtendedLifetime((first, occupied)) {}
    }

    @Test("translucent still frames start from a defined black matte")
    func translucentStillMatte() async throws {
        let scene = SceneV1(style: .flat, background: .init(top: "#00000000", bottom: "#00000000"), nodes: [
            .init(id: "white", kind: .rect, x: 0.4, y: 0.4, w: 0.2, h: 0.2, fill: "#FFFFFF"),
        ])
        let shot = Shot(id: UUID(), range: .init(start: 0, end: 2), visual: .init(
            template: .scene, palette: .neutral, layers: [.scene(scene)], grade: .neutral))
        let source = try PortraitMovie.FrameSource([shot], productName: "Test", assets: [], mode: .photoAndNative,
                                                   in: FileManager.default.temporaryDirectory)
        let pool = try Self.makePool()
        func recycle(_ word: UInt32) throws {
            var pixel = try pool.makeMutablePixelBuffer()
            pixel.accessUnsafeMutableRawPlaneBytes { planes in
                let bytes = planes[0].bytes
                for offset in stride(from: 0, to: bytes.count, by: 4) {
                    bytes.storeBytes(of: word, toByteOffset: offset, as: UInt32.self)
                }
            }
            var buffer: CVReadOnlyPixelBuffer? = CVReadOnlyPixelBuffer(pixel)
            buffer = nil
        }
        try recycle(0xFF00_00FF) // blue in BGRA
        try recycle(0xFFFF_0000) // red in BGRA
        let first = try await source.frame(in: pool)
        let second = try await source.frame(in: pool)
        func pixels(_ frame: CVReadOnlyPixelBuffer) -> [UInt8] {
            frame.accessUnsafeRawPlaneBytes { planes in
                let bytes = planes[0].bytes
                let rowBytes = planes[0].properties.bytesPerRow
                var rgb: [UInt8] = []
                rgb.reserveCapacity(ShotRenderer.width * ShotRenderer.height * 3)
                for y in 0..<ShotRenderer.height {
                    let row = y * rowBytes
                    for x in 0..<ShotRenderer.width {
                        let offset = row + x * 4
                        rgb.append(bytes[offset])
                        rgb.append(bytes[offset + 1])
                        rgb.append(bytes[offset + 2])
                    }
                }
                return rgb
            }
        }
        #expect(pixels(first) == pixels(second))
        #expect(first.accessUnsafeRawPlaneBytes { planes in
            let bytes = planes[0].bytes
            let stride = planes[0].properties.bytesPerRow
            let corner = stride * (ShotRenderer.height - 1) + (ShotRenderer.width - 1) * 4
            return Array(bytes[corner..<(corner + 3)]) as [UInt8]
        } == [UInt8](arrayLiteral: 0, 0, 0))
        #expect(first.accessUnsafeRawPlaneBytes { planes in
            let bytes = planes[0].bytes
            let stride = planes[0].properties.bytesPerRow
            let center = stride * (ShotRenderer.height / 2) + (ShotRenderer.width / 2) * 4
            return Array(bytes[center..<(center + 3)]) as [UInt8]
        } == [UInt8](arrayLiteral: 255, 255, 255))
        withExtendedLifetime((first, second)) {}
    }

    private static func makePool() throws -> CVMutablePixelBuffer.Pool {
        let attributes = CVPixelBufferCreationAttributes(pixelFormatType: .init(rawValue: kCVPixelFormatType_32BGRA),
             size: .init(width: ShotRenderer.width, height: ShotRenderer.height), compatibility: [.cgBitmapContext])
        return try CVMutablePixelBuffer.Pool(pixelBufferAttributes: attributes)
    }
}
