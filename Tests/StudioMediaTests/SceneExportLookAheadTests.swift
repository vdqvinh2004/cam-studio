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
                .init(id: "color", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: color),
            ])
            return Shot(id: UUID(), range: .init(start: start, end: end), visual: .init(
                template: .scene, palette: .neutral, layers: [.scene(scene)]))
        }
        let source = try PortraitMovie.FrameSource([
            shot(start: 3, end: 5, color: "#FF0000"), shot(start: 5, end: 8, color: "#0000FF"),
        ], productName: "Test", assets: [], mode: .photoAndNative, in: FileManager.default.temporaryDirectory)
        let attributes = CVPixelBufferCreationAttributes(pixelFormatType: .init(rawValue: kCVPixelFormatType_32BGRA),
             size: .init(width: ShotRenderer.width, height: ShotRenderer.height), compatibility: [.cgBitmapContext])
        let pool = try CVMutablePixelBuffer.Pool(pixelBufferAttributes: attributes)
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
}
