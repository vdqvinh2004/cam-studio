import AVFoundation
import CoreGraphics
import Foundation
import StudioCore
import StudioMedia
import Testing
@testable import StudioMedia
@testable import CamStudio

@Suite struct SceneLineExportTests {
    @Test func enAndViExportsDrawThePairedScriptLineForBothEditions() async throws {
        let brief = ProductBrief(text: ReviewFixture.prompt, productName: ReviewFixture.productName, facts: ReviewFixture.facts)
        let planned = ReviewFixture.plan(for: brief, episodeID: UUID(), canonRevisionID: UUID())
        let fact = try #require(ReviewFixture.facts.first)
        let enLine = try #require(planned.edition(.en)?.script.first { $0.factID == fact.id })
        let viLine = try #require(planned.edition(.vi)?.script.first { $0.factID == fact.id })
        #expect(enLine.id != viLine.id)
        #expect(enLine.text == fact.text.en && viLine.text == fact.text.vi)

        let lineScene = SceneV1(style: .review, nodes: [
            .init(id: "line", kind: .text, x: 0.5, y: 0.5, slot: .line(enLine.id.uuidString),
                  size: 0.08, color: "#FFFFFF", align: .center, weight: .bold),
        ])
        let referenceScene = SceneV1(style: .review, nodes: [
            .init(id: "line", kind: .text, x: 0.5, y: 0.5, slot: .fact(fact.id.uuidString),
                  size: 0.08, color: "#FFFFFF", align: .center, weight: .bold),
        ])
        let visual = ShotVisual(template: .scene, palette: .neutral, layers: [.scene(lineScene)])
        var shots = planned.shots
        let first = try #require(shots.first)
        shots[0] = Shot(id: first.id, range: first.range, visual: visual)
        let episode = Episode(id: planned.id, brief: planned.brief, canonRevisionID: planned.canonRevisionID,
                              shots: shots, editions: planned.editions)
        try episode.validatePlan(expectedBrief: brief, assets: [])

        // A scene referencing the VI line ID is also valid in both editions.
        var viShots = shots
        viShots[0] = Shot(id: first.id, range: first.range, visual: .init(
            template: .scene, palette: .neutral, layers: [.scene(SceneV1(style: .review, nodes: [
                .init(id: "line", kind: .text, x: 0.5, y: 0.5, slot: .line(viLine.id.uuidString),
                      size: 0.08, color: "#FFFFFF", align: .center, weight: .bold),
            ]))]))
        try Episode(id: episode.id, brief: episode.brief, canonRevisionID: episode.canonRevisionID,
                    shots: viShots, editions: episode.editions).validatePlan(expectedBrief: brief, assets: [])

        let slots = ReviewExport.sceneTextSlots(for: episode, approvedFacts: brief.facts)
        #expect(slots.lines[enLine.id.uuidString] == fact.text)
        #expect(slots.lines[viLine.id.uuidString] == fact.text)
        #expect(slots.facts[fact.id.uuidString] == fact.text)

        let oneFrame = Shot(id: first.id, range: .init(start: 0, end: 4), visual: visual)
        let referenceShot = Shot(id: first.id, range: .init(start: 0, end: 4), visual: .init(
            template: .scene, palette: .neutral, layers: [.scene(referenceScene)]))
        let enLineExport = try await ReviewExport.renderShot(oneFrame, productName: brief.productName, assets: [],
                                                             mode: .photoAndNative, language: .en,
                                                             lines: slots.lines, facts: slots.facts)
        let viLineExport = try await ReviewExport.renderShot(oneFrame, productName: brief.productName, assets: [],
                                                             mode: .photoAndNative, language: .vi,
                                                             lines: slots.lines, facts: slots.facts)
        let enReference = try await ReviewExport.renderShot(referenceShot, productName: brief.productName, assets: [],
                                                            mode: .photoAndNative, language: .en,
                                                            lines: slots.lines, facts: slots.facts)
        let viReference = try await ReviewExport.renderShot(referenceShot, productName: brief.productName, assets: [],
                                                            mode: .photoAndNative, language: .vi,
                                                            lines: slots.lines, facts: slots.facts)
        let enLineFrame = try await firstFramePixels(enLineExport.bytes)
        let viLineFrame = try await firstFramePixels(viLineExport.bytes)
        let enReferenceFrame = try await firstFramePixels(enReference.bytes)
        let viReferenceFrame = try await firstFramePixels(viReference.bytes)
        #expect(distance(enLineFrame, enReferenceFrame) == 0)
        #expect(distance(viLineFrame, viReferenceFrame) == 0)
        #expect(distance(enLineFrame, viLineFrame) > 0)
    }

    private func firstFramePixels(_ movie: Data) async throws -> FramePixels {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "movie.mp4")
        try movie.write(to: file, options: .withoutOverwriting)
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        generator.appliesPreferredTrackTransform = true
        let (image, _) = try await generator.image(at: .zero)
        return try FramePixels(image)
    }

    private func distance(_ lhs: FramePixels, _ rhs: FramePixels) -> Int {
        zip(lhs.data, rhs.data).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
    }
}

private struct FramePixels {
    let data: [UInt8]

    init(_ image: CGImage) throws {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let created: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                          bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        try #require(created)
        data = bytes
    }
}
