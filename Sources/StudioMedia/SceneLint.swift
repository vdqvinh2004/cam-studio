import CoreGraphics
import Foundation
import StudioCore

/// T049/T050 fixed scene lint (FR-012, SC-007): no model call, deterministic findings with plain
/// English and Vietnamese sentences. Canvas geometry is normalized to 1080 x 1920.
public enum SceneLint {
    struct Policy {
        static let minContrastRatio = 4.5
        static let safeMarginFraction = 0.06
        static let maxTextOverlapFraction = 0.25
        static let maxObjectOverlapFraction: CGFloat = 0.30
        static let canvas = CGRect(x: 0, y: 0, width: 1080, height: 1920)
    }

    public struct Input: Codable, Equatable, Sendable {
        let productName: LocalizedText
        let lines: [String: LocalizedText]
        let facts: [String: LocalizedText]

        public init(productName: LocalizedText, lines: [String: LocalizedText] = [:],
                    facts: [String: LocalizedText] = [:]) {
            self.productName = productName
            self.lines = lines
            self.facts = facts
        }

        func resolve(_ slot: SceneTextSlot, language: EditionLanguage) -> String? {
            switch slot {
            case .productName: productName[language]
            case let .line(id): lines[id]?[language]
            case let .fact(id): facts[id]?[language]
            case let .label(name): SceneLabels.text(for: name, language: language)
            }
        }
    }

    private struct Color {
        var r: CGFloat
        var g: CGFloat
        var b: CGFloat
        var a: CGFloat

        func over(_ backdrop: Color) -> Color {
            Color(r: r * a + backdrop.r * (1 - a),
                  g: g * a + backdrop.g * (1 - a),
                  b: b * a + backdrop.b * (1 - a),
                  a: a + backdrop.a * (1 - a))
        }

        var luminance: CGFloat {
            func linear(_ c: CGFloat) -> CGFloat {
                c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        }
    }

    public static func findings(in scene: SceneV1, input: Input) -> [Finding] {
        let canvas = Policy.canvas
        if scene.nodes.isEmpty {
            return [finding(.empty, nodeID: nil,
                            en: "This scene has no elements to show.",
                            vi: "Cảnh này không có phần tử nào để hiển thị.")]
        }
        var result: [Finding] = []
        let palette = scene.palette
        for (index, node) in scene.nodes.enumerated() {
            if let bounds = nodeBounds(node, input: input, palette: palette, canvas: canvas),
               !intersectsCanvas(bounds, canvas: canvas) {
                result.append(finding(.offCanvas, nodeID: node.id,
                                      en: "The node \(node.id) is completely outside the canvas.",
                                      vi: "Phần tử \(node.id) nằm hoàn toàn bên ngoài khung hình."))
            }
            guard node.kind == .text else { continue }
            guard let slot = node.slot else { continue }
            var layouts: [(EditionLanguage, SceneText.Layout)] = []
            for language in [EditionLanguage.en, .vi] {
                guard let text = input.resolve(slot, language: language),
                      let layout = try? SceneText.intrinsic(text, for: node, canvas: canvas) else { continue }
                layouts.append((language, layout))
            }
            guard !layouts.isEmpty else { continue }

            let overflowing = layouts.filter { !canvas.contains($0.1.inkBounds) }
            if !overflowing.isEmpty {
                let languages = Set(overflowing.map(\.0))
                let en: String
                let vi: String
                switch (languages.contains(.en), languages.contains(.vi)) {
                case (true, true):
                    en = "The text on \(node.id) does not fit inside the canvas in English or Vietnamese."
                    vi = "Văn bản trên \(node.id) không vừa trong khung hình ở cả tiếng Anh và tiếng Việt."
                case (true, false):
                    en = "The English text on \(node.id) does not fit inside the canvas."
                    vi = "Văn bản tiếng Anh trên \(node.id) không vừa trong khung hình."
                default:
                    en = "The Vietnamese text on \(node.id) does not fit inside the canvas."
                    vi = "Văn bản tiếng Việt trên \(node.id) không vừa trong khung hình."
                }
                result.append(finding(.textOverflow, nodeID: node.id, en: en, vi: vi))
            }

            let marginX = canvas.width * Policy.safeMarginFraction
            let marginY = canvas.height * Policy.safeMarginFraction
            let safe = canvas.insetBy(dx: marginX, dy: marginY)
            if layouts.contains(where: { !safe.contains($0.1.inkBounds) }) {
                result.append(finding(.margin, nodeID: node.id,
                                      en: "The text on \(node.id) is closer to the edge of the canvas than the 6% safe margin.",
                                      vi: "Văn bản trên \(node.id) cách mép khung hình ít hơn lề an toàn 6%."))
            }

            if let ratio = contrastRatio(node, at: index, scene: scene, layouts: layouts, palette: palette, canvas: canvas),
               ratio < Policy.minContrastRatio {
                let value = String(format: "%.2f", ratio)
                result.append(finding(.contrast, nodeID: node.id,
                                      en: "The text on \(node.id) has contrast \(value):1, below the 4.5:1 minimum.",
                                      vi: "Văn bản trên \(node.id) chỉ đạt độ tương phản \(value):1, thấp hơn mức tối thiểu 4.5:1."))
            }

            if let box = unionBox(layouts.map(\.1.inkBounds)), box.width > 0, box.height > 0 {
                let area = box.width * box.height
                for other in scene.nodes.dropFirst(index + 1) where other.kind != .text {
                    guard let bounds = nodeBounds(other, input: input, palette: palette, canvas: canvas) else { continue }
                    let intersection = box.intersection(bounds)
                    guard !intersection.isNull, !intersection.isEmpty else { continue }
                    let fraction = (intersection.width * intersection.height) / area
                    if fraction > Policy.maxTextOverlapFraction {
                        result.append(finding(.overlap, nodeID: node.id,
                                              en: "The node \(other.id) covers more than 25% of the text box on \(node.id).",
                                              vi: "Phần tử \(other.id) che khuất hơn 25% hộp văn bản trên \(node.id)."))
                        break
                    }
                }
            }
        }
        result.append(contentsOf: objectOverlapFindings(in: scene, input: input, palette: palette, canvas: canvas))
        return result
    }

    private static func objectOverlapFindings(in scene: SceneV1, input: Input, palette: [String],
                                              canvas: CGRect) -> [Finding] {
        struct Target {
            let en: String
            let vi: String
            let bounds: CGRect
            let members: Set<Int>
            let lastIndex: Int
            let characterOnly: Bool
        }
        let shapeKinds: Set<SceneNode.Kind> = [.rect, .ellipse, .poly, .path, .pixelGrid, .gradient]
        var targets: [Target] = []
        for (index, node) in scene.nodes.enumerated() where node.kind == .image {
            guard let bounds = nodeBounds(node, input: input, palette: palette, canvas: canvas),
                  bounds.width > 0, bounds.height > 0 else { continue }
            targets.append(Target(en: "the image \(node.id)", vi: "hình ảnh \(node.id)",
                                  bounds: bounds, members: [index], lastIndex: index, characterOnly: false))
        }
        for (index, node) in scene.nodes.enumerated() where node.kind == .character {
            guard let bounds = nodeBounds(node, input: input, palette: palette, canvas: canvas),
                  bounds.width > 0, bounds.height > 0 else { continue }
            targets.append(Target(en: "the character \(node.id)", vi: "nhân vật \(node.id)",
                                  bounds: bounds, members: [index], lastIndex: index, characterOnly: true))
        }
        if scene.style == .review,
           let firstText = scene.nodes.firstIndex(where: { $0.kind == .text }) {
            var members = Set<Int>()
            var boxes: [CGRect] = []
            for (index, node) in scene.nodes.enumerated() where index < firstText && shapeKinds.contains(node.kind) {
                guard let bounds = nodeBounds(node, input: input, palette: palette, canvas: canvas),
                      bounds.width > 0, bounds.height > 0,
                      bounds.width < canvas.width * 0.8, bounds.height < canvas.height * 0.8 else { continue }
                members.insert(index)
                boxes.append(bounds)
            }
            if let box = unionBox(boxes), let last = members.max(),
               box.width > 0, box.height > 0 {
                targets.append(Target(en: "the hero product", vi: "sản phẩm chính",
                                      bounds: box, members: members, lastIndex: last, characterOnly: false))
            }
        }
        // Large contiguous figures (for example the flat chef) are drawn as many shapes between
        // full-span background bands.
        var runMembers = Set<Int>()
        var runBoxes: [CGRect] = []
        var runLast = 0
        func flushFigure() {
            defer {
                runMembers.removeAll()
                runBoxes.removeAll()
                runLast = 0
            }
            guard runMembers.count >= 3, let box = unionBox(runBoxes),
                  box.width > 0, box.height > 0,
                  box.width * box.height >= canvas.width * canvas.height * 0.05 else { return }
            targets.append(Target(en: "the figure group", vi: "nhóm hình nhân vật",
                                  bounds: box, members: runMembers, lastIndex: runLast, characterOnly: true))
        }
        for (index, node) in scene.nodes.enumerated() {
            guard shapeKinds.contains(node.kind),
                  let bounds = nodeBounds(node, input: input, palette: palette, canvas: canvas),
                  bounds.width > 0, bounds.height > 0 else {
                flushFigure()
                continue
            }
            if bounds.width >= canvas.width * 0.9 || bounds.height >= canvas.height * 0.9 {
                flushFigure()
                continue
            }
            runMembers.insert(index)
            runBoxes.append(bounds)
            runLast = index
        }
        flushFigure()
        guard !targets.isEmpty else { return [] }
        var result: [Finding] = []
        for (index, node) in scene.nodes.enumerated() where node.kind != .text && node.kind != .particles {
            guard let bounds = nodeBounds(node, input: input, palette: palette, canvas: canvas),
                  bounds.width > 0, bounds.height > 0 else { continue }
            for target in targets {
                if target.characterOnly && node.kind != .character { continue }
                guard !target.members.contains(index), index > target.lastIndex else { continue }
                let intersection = bounds.intersection(target.bounds)
                guard !intersection.isNull, !intersection.isEmpty else { continue }
                let fraction = (intersection.width * intersection.height)
                    / (target.bounds.width * target.bounds.height)
                if fraction > Policy.maxObjectOverlapFraction {
                    result.append(finding(.overlap, nodeID: node.id,
                                          en: "The node \(node.id) covers more than 30% of \(target.en).",
                                          vi: "Phần tử \(node.id) che khuất hơn 30% \(target.vi)."))
                    break
                }
            }
        }
        return result
    }

    private static func finding(_ kind: Finding.Kind, nodeID: String?, en: String, vi: String) -> Finding {
        Finding(source: .lint, kind: kind, nodeID: nodeID, text: LocalizedText(en: en, vi: vi))
    }

    private static func unionBox(_ boxes: [CGRect]) -> CGRect? {
        var result: CGRect?
        for box in boxes where !box.isEmpty {
            result = result.map { $0.union(box) } ?? box
        }
        return result
    }

    private static func intersectsCanvas(_ box: CGRect, canvas: CGRect) -> Bool {
        box.width > 0 && box.height > 0 && box.intersects(canvas)
    }

    // MARK: Geometry

    private static func nodeBounds(_ node: SceneNode, input: Input, palette: [String],
                                   canvas: CGRect) -> CGRect? {
        switch node.kind {
        case .rect, .gradient, .image:
            guard let x = node.x, let y = node.y, let w = node.w, let h = node.h else { return nil }
            return CGRect(x: x * canvas.width, y: y * canvas.height,
                          width: w * canvas.width, height: h * canvas.height)
        case .ellipse:
            guard let cx = node.cx, let cy = node.cy, let rx = node.rx, let ry = node.ry else { return nil }
            return CGRect(x: (cx - rx) * canvas.width, y: (cy - ry) * canvas.height,
                          width: 2 * rx * canvas.width, height: 2 * ry * canvas.height)
        case .poly:
            guard let pts = node.pts, !pts.isEmpty else { return nil }
            let xs = pts.map { $0.x * canvas.width }, ys = pts.map { $0.y * canvas.height }
            guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
            return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        case .path:
            guard let commands = node.d, !commands.isEmpty else { return nil }
            var xs: [CGFloat] = [], ys: [CGFloat] = []
            for command in commands {
                switch command {
                case let .move(p), let .line(p):
                    xs.append(p.x); ys.append(p.y)
                case let .quad(c, p):
                    xs.append(contentsOf: [c.x, p.x]); ys.append(contentsOf: [c.y, p.y])
                case let .curve(c1, c2, p):
                    xs.append(contentsOf: [c1.x, c2.x, p.x]); ys.append(contentsOf: [c1.y, c2.y, p.y])
                case .close:
                    break
                }
            }
            guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
            return CGRect(x: minX * canvas.width, y: minY * canvas.height,
                          width: (maxX - minX) * canvas.width, height: (maxY - minY) * canvas.height)
        case .pixelGrid:
            guard let x = node.x, let y = node.y, let w = node.w, let rows = node.rows, !rows.isEmpty else { return nil }
            let columns = rows.map(\.count).max() ?? 0
            guard columns > 0 else { return nil }
            let cell = w * canvas.width / CGFloat(columns)
            return CGRect(x: x * canvas.width, y: y * canvas.height,
                          width: w * canvas.width, height: cell * CGFloat(rows.count))
        case .particles:
            guard let x = node.x, let y = node.y, let w = node.w, let h = node.h else { return nil }
            return CGRect(x: x * canvas.width, y: y * canvas.height,
                          width: w * canvas.width, height: h * canvas.height)
        case .text:
            guard let slot = node.slot else { return nil }
            var boxes: [CGRect] = []
            for language in [EditionLanguage.en, .vi] {
                guard let text = input.resolve(slot, language: language),
                      let layout = try? SceneText.intrinsic(text, for: node, canvas: canvas) else { continue }
                boxes.append(layout.inkBounds)
            }
            return unionBox(boxes)
        case .character:
            guard let x = node.x, let y = node.y, let size = node.size else { return nil }
            let boxWidth = size * canvas.width
            return CGRect(x: x * canvas.width, y: y * canvas.height,
                          width: boxWidth, height: boxWidth * 4 / 3)
        }
    }

    // MARK: Contrast

    private static func contrastRatio(_ node: SceneNode, at index: Int, scene: SceneV1,
                                      layouts: [(EditionLanguage, SceneText.Layout)],
                                      palette: [String], canvas: CGRect) -> CGFloat? {
        guard let token = node.color, let textColor = parseColor(token, palette: palette) else { return nil }
        let box = unionBox(layouts.map(\.1.inkBounds)) ?? CGRect(
            x: CGFloat(node.x ?? 0.5) * canvas.width, y: CGFloat(node.y ?? 0.5) * canvas.height,
            width: 1, height: 1)
        let point = CGPoint(x: box.midX, y: box.midY)
        var backdrop = backgroundColor(at: point, background: scene.background, palette: palette, canvas: canvas)
            ?? Color(r: 0, g: 0, b: 0, a: 1)
        for prior in scene.nodes.prefix(index) {
            guard let over = nodeColor(prior, at: point, palette: palette, canvas: canvas) else { continue }
            backdrop = over.over(backdrop)
        }
        let effectiveText = textColor.over(backdrop)
        let l1 = effectiveText.luminance
        let l2 = backdrop.luminance
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    private static func backgroundColor(at point: CGPoint, background: SceneBackground,
                                       palette: [String], canvas: CGRect) -> Color? {
        guard let top = parseColor(background.top, palette: palette),
              let bottom = parseColor(background.bottom, palette: palette) else { return nil }
        let t = min(1, max(0, (point.y - canvas.minY) / canvas.height))
        return Color(r: top.r + (bottom.r - top.r) * t,
                     g: top.g + (bottom.g - top.g) * t,
                     b: top.b + (bottom.b - top.b) * t,
                     a: top.a + (bottom.a - top.a) * t)
    }

    private static func nodeColor(_ node: SceneNode, at point: CGPoint,
                                  palette: [String], canvas: CGRect) -> Color? {
        let px = point.x / canvas.width
        let py = point.y / canvas.height
        switch node.kind {
        case .rect, .image, .particles, .character:
            guard let x = node.x, let y = node.y, let w = node.w, let h = node.h,
                  px >= x, px <= x + w, py >= y, py <= y + h else { return nil }
            return node.fill.flatMap { parseColor($0, palette: palette) }
        case .gradient:
            guard let x = node.x, let y = node.y, let w = node.w, let h = node.h,
                  px >= x, px <= x + w, py >= y, py <= y + h,
                  let top = node.top.flatMap({ parseColor($0, palette: palette) }),
                  let bottom = node.bottom.flatMap({ parseColor($0, palette: palette) }) else { return nil }
            let t = min(1, max(0, (py - y) / max(1e-9, h)))
            return Color(r: top.r + (bottom.r - top.r) * t,
                         g: top.g + (bottom.g - top.g) * t,
                         b: top.b + (bottom.b - top.b) * t,
                         a: top.a + (bottom.a - top.a) * t)
        case .ellipse:
            guard let cx = node.cx, let cy = node.cy, let rx = node.rx, let ry = node.ry,
                  rx > 0, ry > 0 else { return nil }
            let dx = (px - cx) / rx, dy = (py - cy) / ry
            guard dx * dx + dy * dy <= 1 else { return nil }
            return node.fill.flatMap { parseColor($0, palette: palette) }
        case .poly:
            guard let pts = node.pts, pts.count >= 3, contains(polygon: pts, x: px, y: py) else { return nil }
            return node.fill.flatMap { parseColor($0, palette: palette) }
        case .path, .pixelGrid, .text:
            return nil
        }
    }

    private static func contains(polygon: [ScenePoint], x: Double, y: Double) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in polygon.indices {
            let a = polygon[i], b = polygon[j]
            if (a.y > y) != (b.y > y) {
                let cross = (b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x
                if x < cross { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    private static func parseColor(_ token: String, palette: [String]) -> Color? {
        let hex: String
        if token.first == "p" {
            guard let index = Int(token.dropFirst()), palette.indices.contains(index) else { return nil }
            hex = palette[index]
        } else {
            hex = token
        }
        let length = hex.utf8.count
        guard hex.first == "#", length == 7 || length == 9,
              let packed = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        let rgba = length == 7 ? (packed << 8) | 0xFF : packed
        func channel(_ shift: Int) -> CGFloat { CGFloat((rgba >> shift) & 0xFF) / 255 }
        return Color(r: channel(24), g: channel(16), b: channel(8), a: channel(0))
    }
}
