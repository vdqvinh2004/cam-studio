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

    private static func makePool() throws -> CVMutablePixelBuffer.Pool {
        let attributes = CVPixelBufferCreationAttributes(pixelFormatType: .init(rawValue: kCVPixelFormatType_32BGRA),
             size: .init(width: ShotRenderer.width, height: ShotRenderer.height), compatibility: [.cgBitmapContext])
        return try CVMutablePixelBuffer.Pool(pixelBufferAttributes: attributes)
    }
}
