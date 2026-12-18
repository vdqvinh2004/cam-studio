import Foundation

/// Accessible EN/VI description derived only from scene node kinds, text slots, effects and motion.
/// It never echoes free-form scene data or model prose.
public enum SceneDescription {
    public static func describe(_ scene: SceneV1) -> LocalizedText {
        LocalizedText(en: english(scene), vi: vietnamese(scene))
    }

    public static func text(for scene: SceneV1, language: EditionLanguage) -> String {
        describe(scene)[language]
    }

    private static func english(_ scene: SceneV1) -> String {
        let style = englishStyle(scene.style)
        let counts = nodeKindCounts(scene.nodes)
        let summary = SceneNode.Kind.allCases.compactMap { kind -> String? in
            guard let count = counts[kind], count > 0 else { return nil }
            let names = englishKindNames(kind)
            return "\(count) \(count == 1 ? names.singular : names.plural)"
        }
        var sentences = [
            summary.isEmpty
                ? "\(style) with 0 elements."
                : "\(style) with \(scene.nodes.count) \(scene.nodes.count == 1 ? "element" : "elements"): \(summary.joined(separator: ", "))."
        ]

        let slots = textSlots(scene.nodes)
        if !slots.isEmpty {
            let names = slots.map { englishSlot($0) }
            sentences.append("Text shows: \(names.joined(separator: ", ")).")
        }

        if !scene.effects.isEmpty {
            let names = scene.effects.map { englishEffect($0.kind) }
            sentences.append("Effects: \(names.joined(separator: ", ")).")
        }

        var motion: [String] = []
        if !scene.camera.isEmpty {
            let count = scene.camera.count
            motion.append("camera with \(count) \(count == 1 ? "keyframe" : "keyframes")")
        }
        let animated = scene.nodes.filter { !$0.anim.isEmpty }.count
        if animated > 0 {
            motion.append("\(animated) animated \(animated == 1 ? "element" : "elements")")
        }
        let depth = scene.nodes.filter { $0.depth > 0 }.count
        if depth > 0 {
            motion.append("\(depth) depth \(depth == 1 ? "layer" : "layers")")
        }
        if !motion.isEmpty {
            sentences.append("Motion: \(motion.joined(separator: ", ")).")
        }
        return sentences.joined(separator: " ")
    }

    private static func vietnamese(_ scene: SceneV1) -> String {
        let style = vietnameseStyle(scene.style)
        let counts = nodeKindCounts(scene.nodes)
        let summary = SceneNode.Kind.allCases.compactMap { kind -> String? in
            guard let count = counts[kind], count > 0 else { return nil }
            return "\(count) \(vietnameseKindName(kind))"
        }
        var sentences = [
            summary.isEmpty
                ? "\(style) với 0 phần tử."
                : "\(style) với \(scene.nodes.count) phần tử: \(summary.joined(separator: ", "))."
        ]

        let slots = textSlots(scene.nodes)
        if !slots.isEmpty {
            let names = slots.map { vietnameseSlot($0) }
            sentences.append("Văn bản hiển thị: \(names.joined(separator: ", ")).")
        }

        if !scene.effects.isEmpty {
            let names = scene.effects.map { vietnameseEffect($0.kind) }
            sentences.append("Hiệu ứng: \(names.joined(separator: ", ")).")
        }

        var motion: [String] = []
        if !scene.camera.isEmpty {
            motion.append("camera với \(scene.camera.count) điểm khóa")
        }
        let animated = scene.nodes.filter { !$0.anim.isEmpty }.count
        if animated > 0 {
            motion.append("\(animated) phần tử chuyển động")
        }
        let depth = scene.nodes.filter { $0.depth > 0 }.count
        if depth > 0 {
            motion.append("\(depth) lớp tạo chiều sâu")
        }
        if !motion.isEmpty {
            sentences.append("Chuyển động: \(motion.joined(separator: ", ")).")
        }
        return sentences.joined(separator: " ")
    }

    private static func nodeKindCounts(_ nodes: [SceneNode]) -> [SceneNode.Kind: Int] {
        var counts: [SceneNode.Kind: Int] = [:]
        for node in nodes { counts[node.kind, default: 0] += 1 }
        return counts
    }

    private static func textSlots(_ nodes: [SceneNode]) -> [SceneTextSlot] {
        var seen: Set<String> = []
        var slots: [SceneTextSlot] = []
        for node in nodes where node.kind == .text {
            guard let slot = node.slot else { continue }
            let key: String
            switch slot {
            case .productName: key = "productName"
            case let .line(id): key = "line:\(id)"
            case let .fact(id): key = "fact:\(id)"
            case let .label(name): key = "label:\(name)"
            }
            if seen.insert(key).inserted { slots.append(slot) }
        }
        return slots
    }

    private static func englishStyle(_ style: SceneStyle) -> String {
        switch style {
        case .pixel: "Pixel art scene"
        case .flat: "Flat cartoon scene"
        case .motion: "Motion graphics scene"
        case .review: "Product review scene"
        }
    }

    private static func vietnameseStyle(_ style: SceneStyle) -> String {
        switch style {
        case .pixel: "Cảnh đồ họa điểm ảnh"
        case .flat: "Cảnh hoạt hình phẳng"
        case .motion: "Cảnh đồ họa chuyển động"
        case .review: "Cảnh đánh giá sản phẩm"
        }
    }

    private static func englishKindNames(_ kind: SceneNode.Kind) -> (singular: String, plural: String) {
        switch kind {
        case .rect: ("rectangle", "rectangles")
        case .gradient: ("gradient", "gradients")
        case .ellipse: ("ellipse", "ellipses")
        case .poly: ("polygon", "polygons")
        case .path: ("path", "paths")
        case .text: ("text element", "text elements")
        case .pixelGrid: ("pixel grid", "pixel grids")
        case .particles: ("particle field", "particle fields")
        case .image: ("image", "images")
        case .character: ("character", "characters")
        }
    }

    private static func vietnameseKindName(_ kind: SceneNode.Kind) -> String {
        switch kind {
        case .rect: "hình chữ nhật"
        case .gradient: "dải chuyển màu"
        case .ellipse: "hình elip"
        case .poly: "đa giác"
        case .path: "đường vẽ"
        case .text: "văn bản"
        case .pixelGrid: "lưới điểm ảnh"
        case .particles: "cụm hạt"
        case .image: "hình ảnh"
        case .character: "nhân vật"
        }
    }

    private static func englishSlot(_ slot: SceneTextSlot) -> String {
        switch slot {
        case .productName: "product name"
        case let .line(id): "script line \(id)"
        case let .fact(id): "product fact \(id)"
        case let .label(name): SceneLabels.text(for: name).map { "the label \($0.en)" } ?? "a label"
        }
    }

    private static func vietnameseSlot(_ slot: SceneTextSlot) -> String {
        switch slot {
        case .productName: "tên sản phẩm"
        case let .line(id): "dòng kịch bản \(id)"
        case let .fact(id): "thông tin sản phẩm \(id)"
        case let .label(name): SceneLabels.text(for: name).map { "nhãn \($0.vi)" } ?? "nhãn"
        }
    }

    private static func englishEffect(_ kind: SceneEffect.Kind) -> String {
        switch kind {
        case .vignette: "vignette"
        case .grain: "grain"
        case .scanlines: "scanlines"
        case .bloom: "bloom"
        case .posterize: "posterize"
        }
    }

    private static func vietnameseEffect(_ kind: SceneEffect.Kind) -> String {
        switch kind {
        case .vignette: "viền tối"
        case .grain: "nhiễu hạt"
        case .scanlines: "dòng quét"
        case .bloom: "tỏa sáng"
        case .posterize: "giảm dải màu"
        }
    }
}
