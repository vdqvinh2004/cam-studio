import CoreGraphics
import CoreText
import Foundation
import ImageIO
import StudioCore
@testable import StudioMedia
import Testing
import UniformTypeIdentifiers

@Suite("Scene text and image nodes (T026)")
struct SceneTextTests {
    @Test("renderer draws the chosen edition's slot text over the background")
    func rendersChosenEdition() throws {
        let node = SceneNode(id: "title", kind: .text, x: 0.5, y: 0.5, slot: .productName,
                             size: 0.1, color: "#FFFFFF", align: .center, weight: .bold)
        let scene = SceneV1(style: .review, nodes: [node])
        let input = SceneText.Input(productName: LocalizedText(en: "EN", vi: "VI"))
        let english = try Pixels(SceneRenderer.render(scene, input: input, language: .en))
        let vietnamese = try Pixels(SceneRenderer.render(scene, input: input, language: .vi))
        #expect(try Pixels(SceneRenderer.render(scene, input: input, language: .en)).data == english.data)
        #expect(english.data != vietnamese.data)
        #expect(english.data.filter { $0 > 0x202020FF }.count > 100)
        #expect(vietnamese.data.filter { $0 > 0x202020FF }.count > 100)
    }

    @Test("explicit font list draws every Vietnamese diacritic without missing glyphs (R-06)")
    func vietnameseGlyphsHaveNoMissingGlyphs() throws {
        let sample = "Đèn Mini: ấm áp, Giá rẻ, Ưu điểm, Nhược điểm, ệ ồ ữ ơ ư đ Đ ắ ộ ự ỳ ỵ"
            + " ÀÁÂÃÈÉÊÌÍÒÓÔÕÙÚÝàáâãèéêìíòóôõùúýĂăĐđĨĩŨũƠơƯư"
            + " Ạảấầẩẫậắằẳẵặẹẻẽếềểễệỉịọỏốồổỗộớờởỡợụủứừửữựỳỵỷỹ"
        let canvas = CGRect(x: 0, y: 0, width: 1080, height: 1920)
        for weight in [SceneTextWeight.regular, .bold] {
            let node = SceneNode(id: "vi", kind: .text, x: 0.5, y: 0.5, slot: .productName,
                                 size: 0.06, color: "#FFFFFF", align: .center, weight: weight)
            let layout = try SceneText.layout(sample, for: node, canvas: canvas)
            #expect(CTLineGetStringRange(layout.line).length == sample.utf16.count, "\(weight)")
            #expect(canvas.contains(layout.inkBounds), "\(weight)")
            let runs = try #require(CTLineGetGlyphRuns(layout.line) as? [CTRun])
            for run in runs {
                let count = CTRunGetGlyphCount(run)
                var glyphs = [CGGlyph](repeating: 0, count: count)
                CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
                #expect(!glyphs.contains(0), "missing glyph in \(weight)")
            }
        }
    }

    @Test("image node draws an admitted photo upright with contain and cover fitting")
    func rendersAdmittedPhoto() throws {
        let bytes = try twoTonePNG()
        try withMediaFixture(bytes, name: "photo.png") { url in
            let admitted = try MediaAdmission.importFile(url, kind: .photo, provenance: fixtureRights,
                                                         exportUse: .cleared)
            func render(_ fit: SceneImageFit) throws -> Pixels {
                let node = SceneNode(id: "photo", kind: .image, x: 0.25, y: 0.25, w: 0.5, h: 0.25,
                                     assetDigest: admitted.asset.digest, fit: fit)
                let scene = SceneV1(style: .review, nodes: [node])
                return try Pixels(SceneRenderer.render(scene, assets: [admitted]))
            }
            let contain = try render(.contain)
            // Photo aspect 20:12 inside a 540 x 480 box: 540 x 324 centered vertically.
            #expect(contain.red(540, 600) > 0xC0) // red top half, upright
            #expect(contain.blue(540, 840) > 0xC0) // blue bottom half
            #expect(contain.data[480 * contain.width + 270] == 0x000000FF) // contain leaves background at corner
            let cover = try render(.cover)
            #expect(cover.data[480 * cover.width + 270] != 0x000000FF)
            #expect(contain.width == 1080 && contain.height == 1920)
        }
    }

    @Test("256 tiny views of one 6000x4000 photo prepare one bounded decode (review-2 finding 4)")
    func tinyViewsShareOneBoundedPhotoDecode() throws {
        let bytes = try fixturePhoto(.png, width: 6000, height: 4000)
        try withMediaFixture(bytes, name: "large-photo.png") { url in
            let admitted = try MediaAdmission.importFile(url, kind: .photo, provenance: fixtureRights,
                                                         exportUse: .cleared)
            let nodes = (0..<256).map { index in
                SceneNode(id: "view\(index)", kind: .image,
                          x: 0.01 * Double(index % 16), y: 0.01 * Double(index / 16),
                          w: 0.01, h: 0.01, assetDigest: admitted.asset.digest, fit: .cover)
            }
            let scene = SceneV1(style: .review, nodes: nodes)
            let prepared = try SceneRenderer.preparePhotos(for: scene, at: 0, assets: [admitted])
            #expect(prepared.count == 1)
            let photo = try #require(prepared[admitted.asset.digest])
            #expect(max(photo.width, photo.height) <= 64)
            let rendered = try SceneRenderer.render(scene, assets: [admitted])
            #expect(rendered.width == 1080 && rendered.height == 1920)
            let pixels = try Pixels(rendered)
            #expect(pixels.red(5, 10) > 0xC0)
        }
    }

    private func twoTonePNG() throws -> Data {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: 20, height: 12, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: space,
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 20, height: 12))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 6, width: 20, height: 6))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        try #require(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private struct Pixels {
        let width: Int
        let height: Int
        let data: [UInt32]

        init(_ image: CGImage) throws {
            width = image.width
            height = image.height
            let raw = try #require(image.dataProvider?.data as Data?)
            let bytesPerRow = image.bytesPerRow
            var result = [UInt32](repeating: 0, count: image.width * image.height)
            for y in 0..<image.height {
                for x in 0..<image.width {
                    let start = y * bytesPerRow + x * 4
                    result[y * image.width + x] = raw[start..<start + 4].reduce(0) { ($0 << 8) | UInt32($1) }
                }
            }
            data = result
        }

        subscript(x: Int, y: Int) -> UInt32 { data[y * width + x] }
        func red(_ x: Int, _ y: Int) -> UInt32 { (self[x, y] >> 24) & 0xFF }
        func blue(_ x: Int, _ y: Int) -> UInt32 { (self[x, y] >> 8) & 0xFF }
    }
}
