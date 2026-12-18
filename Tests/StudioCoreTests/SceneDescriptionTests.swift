import Foundation
import StudioCore
import Testing

private enum DescriptionFixtures {
    static func text(id: String, slot: SceneTextSlot, x: Double = 0.5) -> SceneNode {
        SceneNode(id: id, kind: .text, x: x, y: 0.5, slot: slot, size: 0.05)
    }

    static func allKindsScene() -> SceneV1 {
        let animated = SceneNode(id: "mover", kind: .rect, depth: 0.4, anim: [
            SceneAnimationTrack(prop: "x", keys: [
                SceneAnimationKey(t: 0, value: .number(0)),
                SceneAnimationKey(t: 1, value: .number(1)),
            ]),
        ], x: 0, y: 0, w: 0.2, h: 0.2, fill: "#000000")
        return SceneV1(
            style: .pixel,
            nodes: [
                animated,
                SceneNode(id: "r2", kind: .rect, x: 0, y: 0, w: 1, h: 1),
                SceneNode(id: "grad", kind: .gradient, x: 0, y: 0, w: 1, h: 1),
                SceneNode(id: "ell", kind: .ellipse, cx: 0.5, cy: 0.5, rx: 0.2, ry: 0.2),
                SceneNode(id: "poly", kind: .poly, pts: []),
                SceneNode(id: "path", kind: .path, d: []),
                text(id: "product", slot: .productName),
                text(id: "line", slot: .line("line-7")),
                text(id: "fact", slot: .fact("fact-3")),
                text(id: "price", slot: .label("price")),
                text(id: "unknown", slot: .label("Free-form model prose")),
                SceneNode(id: "grid", kind: .pixelGrid, x: 0, y: 0, w: 1, rows: ["x"], colors: ["x": "#000000"]),
                SceneNode(id: "dust", kind: .particles, x: 0, y: 0, w: 1, h: 1, size: 0.01, count: 10),
                SceneNode(id: "photo", kind: .image, x: 0, y: 0, w: 1, h: 1, assetDigest: "abc"),
                SceneNode(id: "hero", kind: .character, x: 0, y: 0, size: 0.4, ref: "mika", pose: "idle", expression: "happy"),
            ],
            camera: [
                SceneCameraKeyframe(t: 0, scale: 1),
                SceneCameraKeyframe(t: 1, scale: 1.1),
            ],
            effects: [
                SceneEffect(kind: .vignette, amount: 0.2),
                SceneEffect(kind: .grain, amount: 0.1),
                SceneEffect(kind: .scanlines, amount: 0.1),
                SceneEffect(kind: .bloom, amount: 0.2),
                SceneEffect(kind: .posterize, levels: 4),
            ])
    }
}

@Test func descriptionIsDerivedFromNodeKindsAndTextSlotsInBothLanguages() throws {
    let scene = DescriptionFixtures.allKindsScene()
    let description = SceneDescription.describe(scene)
    let en = description.en
    let vi = description.vi

    #expect(en == description[.en])
    #expect(vi == description[.vi])
    #expect(SceneDescription.text(for: scene, language: .en) == en)
    #expect(SceneDescription.text(for: scene, language: .vi) == vi)
    #expect(SceneDescription.describe(scene) == description)

    #expect(en.contains("Pixel art scene"))
    #expect(en.contains("15 elements"))
    #expect(en.contains("2 rectangles"))
    #expect(en.contains("1 gradient"))
    #expect(en.contains("1 ellipse"))
    #expect(en.contains("1 polygon"))
    #expect(en.contains("1 path"))
    #expect(en.contains("5 text elements"))
    #expect(en.contains("1 pixel grid"))
    #expect(en.contains("1 particle field"))
    #expect(en.contains("1 image"))
    #expect(en.contains("1 character"))

    #expect(en.contains("product name"))
    #expect(en.contains("script line line-7"))
    #expect(en.contains("product fact fact-3"))
    #expect(en.contains("the label Price"))
    #expect(!en.contains("Free-form model prose"))
    #expect(!vi.contains("Free-form model prose"))

    #expect(en.contains("camera with 2 keyframes"))
    #expect(en.contains("1 animated element"))
    #expect(en.contains("1 depth layer"))
    #expect(en.contains("Effects: vignette, grain, scanlines, bloom, posterize"))

    #expect(vi.contains("Cảnh đồ họa điểm ảnh"))
    #expect(vi.contains("15 phần tử"))
    #expect(vi.contains("2 hình chữ nhật"))
    #expect(vi.contains("1 dải chuyển màu"))
    #expect(vi.contains("1 hình elip"))
    #expect(vi.contains("1 đa giác"))
    #expect(vi.contains("1 đường vẽ"))
    #expect(vi.contains("5 văn bản"))
    #expect(vi.contains("1 lưới điểm ảnh"))
    #expect(vi.contains("1 cụm hạt"))
    #expect(vi.contains("1 hình ảnh"))
    #expect(vi.contains("1 nhân vật"))
    #expect(vi.contains("tên sản phẩm"))
    #expect(vi.contains("dòng kịch bản line-7"))
    #expect(vi.contains("thông tin sản phẩm fact-3"))
    #expect(vi.contains("nhãn Giá"))
    #expect(vi.contains("camera với 2 điểm khóa"))
    #expect(vi.contains("1 phần tử chuyển động"))
    #expect(vi.contains("1 lớp tạo chiều sâu"))
    #expect(vi.contains("Hiệu ứng: viền tối, nhiễu hạt, dòng quét, tỏa sáng, giảm dải màu"))
    #expect(en != vi)
}

@Test func descriptionCoversEachStyleAndEmptyScene() throws {
    let styleNames: [(SceneStyle, String, String)] = [
        (.pixel, "Pixel art scene", "Cảnh đồ họa điểm ảnh"),
        (.flat, "Flat cartoon scene", "Cảnh hoạt hình phẳng"),
        (.motion, "Motion graphics scene", "Cảnh đồ họa chuyển động"),
        (.review, "Product review scene", "Cảnh đánh giá sản phẩm"),
    ]
    for (style, en, vi) in styleNames {
        let scene = SceneV1(style: style, nodes: [
            SceneNode(id: "card", kind: .rect, x: 0, y: 0, w: 1, h: 1),
            DescriptionFixtures.text(id: "title", slot: .productName),
        ])
        let description = SceneDescription.describe(scene)
        #expect(description.en.hasPrefix(en))
        #expect(description.vi.hasPrefix(vi))
        #expect(description.en.contains("Text shows: product name."))
        #expect(description.vi.contains("Văn bản hiển thị: tên sản phẩm."))
        #expect(!description.en.contains("Effects:"))
        #expect(!description.en.contains("Motion:"))
    }

    let empty = SceneDescription.describe(SceneV1(style: .flat, nodes: []))
    #expect(empty.en == "Flat cartoon scene with 0 elements.")
    #expect(empty.vi == "Cảnh hoạt hình phẳng với 0 phần tử.")
}
