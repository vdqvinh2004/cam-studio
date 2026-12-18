import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import StudioCore
@testable import StudioMedia
import Testing

@Suite("Scene selective render (review-2 finding 1)")
struct SceneReplacementFinding1Tests {
    @Test("scene replacement renders its pixels and preserves the other three shots' media")
    func sceneReplacementPixelsAndPreservedMedia() async throws {
        let fixture = try FourShotFixture()
        let scene = SceneV1(style: .flat, nodes: [
            .init(id: "red", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#FF0000"),
        ])
        let target = fixture.episode.shots[0]
        let intent = EditIntent(baseRevisionID: fixture.base, episodeID: fixture.episode.id,
                                operation: .replaceScene(shotID: target.id, scene: scene))
        let scope = try intent.scope(in: fixture.episode, acceptedHead: fixture.base,
                                     assets: fixture.assets.map(\.asset))
        let candidate = try await SelectiveRender.apply(intent, to: fixture.episode, acceptedHead: fixture.base,
                                                        approvedScope: scope, assets: fixture.assets,
                                                        approvedFacts: fixture.episode.brief.facts,
                                                        mode: .photoAndNative)
        #expect(candidate.scope.targetIDs == [.shotRender(shotID: target.id)])
        let created = try #require(candidate.createdAssets.first)
        #expect(candidate.episode.shots[0].renderAssetDigest == created.asset.digest)
        #expect(candidate.createdAssets.count == 1)

        for (before, after) in zip(fixture.episode.shots.dropFirst(), candidate.episode.shots.dropFirst()) {
            #expect(after == before)
            #expect(after.renderAssetDigest == before.renderAssetDigest)
        }
        for preserved in fixture.assets.dropFirst() {
            #expect(Asset.sha256(of: preserved.bytes) == preserved.asset.digest)
        }

        let frame = try await firstFrame(from: created.bytes)
        let center = frame.pixel(x: ShotRenderer.width / 2, y: ShotRenderer.height / 2)
        #expect(center.r > 200)
        #expect(center.g < 40 && center.b < 40)
    }

    @Test("a label-price replacement renders Price and Giá per edition without reusing one cached movie")
    func editionDependentSceneReplacement() async throws {
        let fixture = try FourShotFixture()
        let scene = SceneV1(style: .review, nodes: [
            .init(id: "price", kind: .text, x: 0.5, y: 0.5, slot: .label("price"),
                  size: 0.08, color: "#FFFFFF", align: .center, weight: .bold),
        ])
        let target = fixture.episode.shots[0]
        let intent = EditIntent(baseRevisionID: fixture.base, episodeID: fixture.episode.id,
                                operation: .replaceScene(shotID: target.id, scene: scene))
        let scope = try intent.scope(in: fixture.episode, acceptedHead: fixture.base,
                                     assets: fixture.assets.map(\.asset))
        let candidate = try await SelectiveRender.apply(intent, to: fixture.episode, acceptedHead: fixture.base,
                                                        approvedScope: scope, assets: fixture.assets,
                                                        approvedFacts: fixture.episode.brief.facts,
                                                        mode: .photoAndNative)
        let created = try #require(candidate.createdAssets.first)
        let cached = try await firstFrame(from: created.bytes)
        let shotWithDigest = candidate.episode.shots[0]
        let shotWithoutDigest = Shot(id: shotWithDigest.id, range: shotWithDigest.range, visual: shotWithDigest.visual)

        let candidateVI = try await firstFrame(from: try await oneFrameMovie(
            shot: shotWithDigest, episode: candidate.episode, assets: candidate.createdAssets + fixture.assets,
            language: .vi, facts: fixture.episode.brief.facts))
        let expectedEN = try await firstFrame(from: try await oneFrameMovie(
            shot: shotWithoutDigest, episode: candidate.episode, assets: fixture.assets,
            language: .en, facts: fixture.episode.brief.facts))
        let expectedVI = try await firstFrame(from: try await oneFrameMovie(
            shot: shotWithoutDigest, episode: candidate.episode, assets: fixture.assets,
            language: .vi, facts: fixture.episode.brief.facts))

        #expect(expectedEN.data != expectedVI.data)
        #expect(cached.data != candidateVI.data)
        #expect(distance(candidateVI, expectedVI) < distance(candidateVI, cached))
    }

    private func distance(_ lhs: FramePixels, _ rhs: FramePixels) -> Int {
        zip(lhs.data, rhs.data).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
    }

    private func oneFrameMovie(shot: Shot, episode: Episode, assets: [MediaAdmission.Admitted],
                               language: EditionLanguage, facts: [ProductFact]) async throws -> Data {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let scratch = root.appending(path: "scratch", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        let slots = ReviewExport.sceneTextSlots(for: episode, approvedFacts: facts)
        let source = try PortraitMovie.FrameSource([shot], productName: episode.brief.productName,
                                                   assets: assets, mode: .photoAndNative, in: scratch,
                                                   language: language, lines: slots.lines, facts: slots.facts)
        let movie = root.appending(path: "frame.mp4")
        try await PortraitMovie.write(to: movie, frameCount: 1, audio: nil, source: source)
        return try Data(contentsOf: movie)
    }

    private func firstFrame(from movie: Data) async throws -> FramePixels {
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
}

private struct FourShotFixture {
    let base = UUID()
    let episode: Episode
    let assets: [MediaAdmission.Admitted]

    init() throws {
        let brief = ProductBrief(text: "Synthetic product review", productName: "Bình Sao")
        let ordered = [FrameRange(start: 0, end: 4), .init(start: 4, end: 300),
                       .init(start: 300, end: 600), .init(start: 600, end: 900)]
        var preserved: [MediaAdmission.Admitted] = []
        for index in 0..<4 {
            let bytes = Data("preserved shot render \(index)".utf8)
            let asset = Asset(digest: Asset.sha256(of: bytes), kind: .shotRender, format: .mp4,
                              provenance: .init(origin: .rendered(engine: "Fixture", revision: "1"),
                                                source: "Fixture shot", rights: "Test-owned"),
                              exportUse: .cleared)
            preserved.append(MediaAdmission.Admitted(asset: asset, bytes: bytes))
        }
        assets = preserved
        let shots = ordered.enumerated().map { index, range in
            Shot(id: UUID(), range: range,
                 visual: .init(template: .productCard, palette: index == 0 ? .neutral : .warm,
                               layers: [.accent, .productName]),
                 renderAssetDigest: preserved[index].asset.digest)
        }
        let lineID = UUID()
        let editions = [EditionLanguage.en, .vi].map { language in
            CutEdition(language: language, script: [ScriptLine(id: lineID, text: brief.productName)])
        }
        episode = Episode(id: UUID(), brief: brief, canonRevisionID: UUID(), shots: shots, editions: editions)
    }
}

private struct FramePixels {
    let width: Int
    let height: Int
    let data: [UInt8]

    init(_ image: CGImage) throws {
        width = image.width
        height = image.height
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let created: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                          bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                return false
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        try #require(created)
        data = bytes
    }

    func pixel(x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let index = (y * width + x) * 4
        return (data[index], data[index + 1], data[index + 2], data[index + 3])
    }
}
