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
        let productLineID = UUID()
        let factLineID = UUID()
        let editions = [EditionLanguage.en, .vi].map { language in
            CutEdition(language: language, script: [
                ScriptLine(id: productLineID, text: brief.productName),
                ScriptLine(id: factLineID, text: fact.text[language], factID: fact.id),
            ])
        }
        #expect(editions.count == 2)
        let lineScene = SceneV1(style: .review, nodes: [
            .init(id: "line", kind: .text, x: 0.5, y: 0.5, slot: .line(factLineID.uuidString),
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
                              shots: shots, editions: editions)
        try episode.validatePlan(expectedBrief: brief, assets: [])

        let slots = ReviewExport.sceneTextSlots(for: episode, approvedFacts: brief.facts)
        #expect(slots.lines[factLineID.uuidString] == fact.text)
        #expect(slots.lines[productLineID.uuidString] == .init(en: brief.productName, vi: brief.productName))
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

    @Test func crossEditionLineIDConflictRefusesInsteadOfSelectingWrongFact() async throws {
        let price = ProductFact(id: UUID(), text: .init(en: "Price is low.", vi: "Giá thấp."))
        let weight = ProductFact(id: UUID(), text: .init(en: "Weight is light.", vi: "Trọng lượng nhẹ."))
        let brief = ProductBrief(text: ReviewFixture.prompt, productName: ReviewFixture.productName, facts: [price, weight])
        let a = UUID(), b = UUID(), c = UUID()
        let scene = SceneV1(style: .review, nodes: [
            .init(id: "line", kind: .text, x: 0.5, y: 0.5, slot: .line(a.uuidString),
                  size: 0.08, color: "#FFFFFF", align: .center, weight: .bold),
        ])
        let visual = ShotVisual(template: .scene, palette: .neutral, layers: [.scene(scene)])
        let product = ShotVisual(template: .productCard, palette: .neutral, layers: [.productName])
        let ranges = [FrameRange(start: 0, end: 300), .init(start: 300, end: 600), .init(start: 600, end: 900)]
        let shots = zip(ranges, [visual, product, product]).map { Shot(id: UUID(), range: $0, visual: $1) }
        let editions = [
            CutEdition(language: .en, script: [
                ScriptLine(id: a, text: price.text.en, factID: price.id),
                ScriptLine(id: b, text: weight.text.en, factID: weight.id),
            ]),
            CutEdition(language: .vi, script: [
                ScriptLine(id: a, text: weight.text.vi, factID: weight.id),
                ScriptLine(id: c, text: price.text.vi, factID: price.id),
            ]),
        ]
        let episode = Episode(id: UUID(), brief: brief, canonRevisionID: UUID(), shots: shots, editions: editions)
        let slots = ReviewExport.sceneTextSlots(for: episode, approvedFacts: brief.facts)
        #expect(slots.lines[a.uuidString] == nil)
        #expect(slots.lines[b.uuidString] == nil)
        #expect(slots.lines[c.uuidString] == nil)
        #expect(throws: CutPlanError.invalidEditions) {
            try episode.validatePlan(expectedBrief: brief, assets: [])
        }
        let oneFrame = Shot(id: shots[0].id, range: .init(start: 0, end: 4), visual: shots[0].visual)
        do {
            _ = try await ReviewExport.renderShot(oneFrame, productName: brief.productName, assets: [],
                                                  mode: .photoAndNative, language: .vi,
                                                  lines: slots.lines, facts: slots.facts)
            Issue.record("conflicting line ID rendered")
        } catch let error as SceneDecodeError {
            #expect(error.reason == .badReference)
        }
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
