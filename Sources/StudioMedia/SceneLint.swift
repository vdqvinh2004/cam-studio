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

    /// Oriented photo dimensions and, when the source has any transparent pixels, a small
    /// top-to-bottom alpha mask used to measure visible image coverage without decoding per lint.
    public struct ImageInfo: Codable, Equatable, Sendable {
        public struct AlphaMask: Codable, Equatable, Sendable {
            public let width: Int
            public let height: Int
            public let values: [UInt8]

            public init(width: Int, height: Int, values: [UInt8]) {
                self.width = width
                self.height = height
                self.values = values
            }
        }

        public let pixelWidth: Int
        public let pixelHeight: Int
        public let alphaMask: AlphaMask?

        public init(pixelWidth: Int, pixelHeight: Int, alphaMask: AlphaMask? = nil) {
            self.pixelWidth = pixelWidth
            self.pixelHeight = pixelHeight
            self.alphaMask = alphaMask
        }

        public init(width: Int, height: Int, alphaMask: AlphaMask? = nil) {
            self.init(pixelWidth: width, pixelHeight: height, alphaMask: alphaMask)
        }
    }

    public struct Input: Codable, Equatable, Sendable {
        let productName: LocalizedText
        let lines: [String: LocalizedText]
        let facts: [String: LocalizedText]
        let images: [String: ImageInfo]

        public init(productName: LocalizedText, lines: [String: LocalizedText] = [:],
                    facts: [String: LocalizedText] = [:], images: [String: ImageInfo] = [:]) {
            self.productName = productName
            self.lines = lines
            self.facts = facts
            self.images = images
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

    /// Builds lint image metadata from admitted package assets and their bytes; invalid or
    /// absent image records are skipped rather than guessed.
    public static func imageInfos(assets: [Asset], media: [String: Data]) -> [String: ImageInfo] {
        var result: [String: ImageInfo] = [:]
        for asset in assets where asset.kind == .photo {
            guard let bytes = media[asset.digest], let info = imageInfo(for: asset, bytes: bytes) else { continue }
            result[asset.digest] = info
        }
        return result
    }

    public static func imageInfo(for asset: Asset, bytes: Data) -> ImageInfo? {
        guard asset.kind == .photo,
              let dimensions = try? MediaAdmission.photoDimensions(bytes),
              dimensions.width > 0, dimensions.height > 0 else { return nil }
        guard asset.format == .png else {
            return ImageInfo(pixelWidth: dimensions.width, pixelHeight: dimensions.height)
        }
        guard let image = try? MediaAdmission.preparedPhoto(bytes, maxPixelSize: 64) else { return nil }
        return ImageInfo(pixelWidth: dimensions.width, pixelHeight: dimensions.height,
                         alphaMask: alphaMask(of: image))
    }

    private static func alphaMask(of image: CGImage) -> ImageInfo.AlphaMask? {
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: &pixels, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var values = [UInt8](repeating: 0, count: width * height)
        var visible = 0
        for index in 0..<(width * height) {
            let alpha = pixels[index * 4 + 3]
            if alpha > 0 {
                values[index] = 1
                visible += 1
            }
        }
        return visible == width * height ? nil : ImageInfo.AlphaMask(width: width, height: height, values: values)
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

            if let box = unionBox(layouts.map(\.1.inkBounds)), box.width > 0, box.height > 0,
               let mask = CoverageCanvas(region: box, canvas: canvas, palette: palette) {
                let total = CoverageCanvas.samples * CoverageCanvas.samples
                for other in scene.nodes.dropFirst(index + 1) where other.kind != .text && other.kind != .particles {
                    mask.clear()
                    mask.draw(other, images: input.images)
                    let covered = mask.mask.reduce(0) { $0 + ($1 ? 1 : 0) }
                    if CGFloat(covered) / CGFloat(total) > Policy.maxTextOverlapFraction {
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

    private final class CoverageCanvas {
        static let samples = 64

        let columns = samples
        let rows = samples
        let region: CGRect
        let canvas: CGRect
        let palette: [String]
        private let context: CGContext
        private let data: UnsafeMutableRawPointer
        private let byteCount: Int

        init?(region: CGRect, canvas: CGRect, palette: [String]) {
            guard region.width > 0, region.height > 0, region.width.isFinite, region.height.isFinite else { return nil }
            self.region = region
            self.canvas = canvas
            self.palette = palette
            byteCount = columns * rows * 4
            data = .allocate(byteCount: byteCount, alignment: 1)
            data.initializeMemory(as: UInt8.self, repeating: 0, count: byteCount)
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: data, width: columns, height: rows,
                                          bitsPerComponent: 8, bytesPerRow: columns * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                data.deallocate()
                return nil
            }
            self.context = context
            let sx = CGFloat(columns) / region.width
            let sy = CGFloat(rows) / region.height
            context.concatenate(CGAffineTransform(a: sx, b: 0, c: 0, d: sy,
                                                  tx: -region.minX * sx, ty: -region.minY * sy))
        }

        deinit { data.deallocate() }

        func clear() {
            data.initializeMemory(as: UInt8.self, repeating: 0, count: byteCount)
        }

        var mask: [Bool] {
            let bytes = data.bindMemory(to: UInt8.self, capacity: byteCount)
            var result = [Bool](repeating: false, count: columns * rows)
            for index in 0..<(columns * rows) {
                result[index] = bytes[index * 4 + 3] > 0
            }
            return result
        }

        func draw(_ node: SceneNode, images: [String: ImageInfo]) {
            guard !isAlwaysTransparent(node) else { return }
            context.saveGState()
            defer { context.restoreGState() }
            switch node.kind {
            case .text, .particles:
                return
            case .gradient:
                guard let x = node.x, let y = node.y, let w = node.w, let h = node.h else { return }
                let box = CGRect(x: x * canvas.width, y: y * canvas.height,
                                 width: w * canvas.width, height: h * canvas.height)
                let topAlpha = node.top.flatMap { parseColor($0, palette: palette)?.a } ?? 0
                let bottomAlpha = node.bottom.flatMap { parseColor($0, palette: palette)?.a } ?? 0
                guard topAlpha > 0 || bottomAlpha > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
                      let top = CGColor(colorSpace: space, components: [1, 1, 1, max(0, topAlpha)]),
                      let bottom = CGColor(colorSpace: space, components: [1, 1, 1, max(0, bottomAlpha)]),
                      let gradient = CGGradient(colorsSpace: space, colors: [top, bottom] as CFArray, locations: nil) else { return }
                context.clip(to: box)
                context.drawLinearGradient(gradient, start: CGPoint(x: box.midX, y: box.minY),
                                           end: CGPoint(x: box.midX, y: box.maxY), options: [])
            case .rect:
                guard let x = node.x, let y = node.y, let w = node.w, let h = node.h else { return }
                let box = CGRect(x: x * canvas.width, y: y * canvas.height,
                                 width: w * canvas.width, height: h * canvas.height)
                let radius = min(CGFloat(node.radius ?? 0) * canvas.width, min(box.width, box.height) / 2)
                paint(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil), node)
            case .ellipse:
                guard let cx = node.cx, let cy = node.cy, let rx = node.rx, let ry = node.ry else { return }
                let box = CGRect(x: (cx - rx) * canvas.width, y: (cy - ry) * canvas.height,
                                 width: 2 * rx * canvas.width, height: 2 * ry * canvas.height)
                paint(CGPath(ellipseIn: box, transform: nil), node)
            case .poly:
                guard let pts = node.pts, pts.count >= 3 else { return }
                let path = CGMutablePath()
                path.addLines(between: pts.map { CGPoint(x: $0.x * canvas.width, y: $0.y * canvas.height) })
                path.closeSubpath()
                paint(path, node)
            case .path:
                guard let commands = node.d, !commands.isEmpty else { return }
                let path = CGMutablePath()
                for command in commands {
                    switch command {
                    case let .move(p): path.move(to: CGPoint(x: p.x * canvas.width, y: p.y * canvas.height))
                    case let .line(p): path.addLine(to: CGPoint(x: p.x * canvas.width, y: p.y * canvas.height))
                    case let .quad(c, p): path.addQuadCurve(to: CGPoint(x: p.x * canvas.width, y: p.y * canvas.height),
                                                            control: CGPoint(x: c.x * canvas.width, y: c.y * canvas.height))
                    case let .curve(c1, c2, p):
                        path.addCurve(to: CGPoint(x: p.x * canvas.width, y: p.y * canvas.height),
                                      control1: CGPoint(x: c1.x * canvas.width, y: c1.y * canvas.height),
                                      control2: CGPoint(x: c2.x * canvas.width, y: c2.y * canvas.height))
                    case .close: path.closeSubpath()
                    }
                }
                paint(path, node)
            case .pixelGrid:
                guard let rows = node.rows, let first = rows.first, !first.isEmpty,
                      let colors = node.colors, let x = node.x, let y = node.y, let w = node.w else { return }
                let cell = CGFloat(w) * canvas.width / CGFloat(first.count)
                let originX = CGFloat(x) * canvas.width, originY = CGFloat(y) * canvas.height
                for (rowIndex, row) in rows.enumerated() {
                    for (columnIndex, character) in row.enumerated() {
                        guard let token = colors[String(character)],
                              let color = parseColor(token, palette: palette), color.a > 0 else { continue }
                        context.setFillColor(white(alpha: 1))
                        context.fill(CGRect(x: originX + CGFloat(columnIndex) * cell,
                                            y: originY + CGFloat(rowIndex) * cell,
                                            width: cell, height: cell))
                    }
                }
            case .image:
                drawImage(node, images: images)
            case .character:
                guard let x = node.x, let y = node.y, let size = node.size else { return }
                let boxWidth = CGFloat(size) * canvas.width
                let box = CGRect(x: CGFloat(x) * canvas.width, y: CGFloat(y) * canvas.height,
                                 width: boxWidth, height: boxWidth * 4 / 3)
                context.setFillColor(white(alpha: 1))
                context.fill(box)
            }
        }

        private func drawImage(_ node: SceneNode, images: [String: ImageInfo]) {
            guard let x = node.x, let y = node.y, let w = node.w, let h = node.h else { return }
            let box = CGRect(x: x * canvas.width, y: y * canvas.height,
                             width: w * canvas.width, height: h * canvas.height)
            guard box.width > 0, box.height > 0 else { return }
            let info = node.assetDigest.flatMap { images[$0] }
            let contain = (node.fit ?? .cover) == .contain
            let aspect: CGFloat
            if let info, info.pixelWidth > 0, info.pixelHeight > 0 {
                aspect = CGFloat(info.pixelWidth) / CGFloat(info.pixelHeight)
            } else if contain {
                // shortcut: unknown contain metadata assumes 16:9; production supplies dimensions.
                aspect = 16.0 / 9.0
            } else {
                aspect = box.width / box.height
            }
            let boxAspect = box.width / box.height
            let target: CGRect
            if contain {
                if aspect > boxAspect {
                    let width = box.width, height = width / aspect
                    target = CGRect(x: box.minX, y: box.midY - height / 2, width: width, height: height)
                } else {
                    let height = box.height, width = height * aspect
                    target = CGRect(x: box.midX - width / 2, y: box.minY, width: width, height: height)
                }
            } else if aspect > boxAspect {
                let height = box.height, width = height * aspect
                target = CGRect(x: box.midX - width / 2, y: box.minY, width: width, height: height)
            } else {
                let width = box.width, height = width / aspect
                target = CGRect(x: box.minX, y: box.midY - height / 2, width: width, height: height)
            }
            context.saveGState()
            defer { context.restoreGState() }
            context.clip(to: box)
            if let mask = info?.alphaMask {
                guard let maskImage = Self.maskImage(mask) else { return }
                context.interpolationQuality = .none
                context.draw(maskImage, in: target)
            } else {
                context.setFillColor(white(alpha: 1))
                context.fill(target)
            }
        }

        private static func maskImage(_ mask: ImageInfo.AlphaMask) -> CGImage? {
            let width = mask.width, height = mask.height
            guard width > 0, height > 0, mask.values.count == width * height else { return nil }
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            for index in 0..<(width * height) where mask.values[index] != 0 {
                pixels[index * 4] = 255
                pixels[index * 4 + 1] = 255
                pixels[index * 4 + 2] = 255
                pixels[index * 4 + 3] = 255
            }
            let data = Data(pixels)
            guard let provider = CGDataProvider(data: data as CFData) else { return nil }
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                           bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }

        private func paint(_ path: CGPath, _ node: SceneNode) {
            if let fill = node.fill, let color = parseColor(fill, palette: palette), color.a > 0 {
                context.addPath(path)
                context.setFillColor(white(alpha: 1))
                context.fillPath()
            }
            let lineWidth = CGFloat(node.strokeW ?? 0.004) * canvas.width
            if lineWidth > 0, let stroke = node.stroke,
               let color = parseColor(stroke, palette: palette), color.a > 0 {
                context.addPath(path)
                context.setStrokeColor(white(alpha: 1))
                context.setLineWidth(lineWidth)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                context.strokePath()
            }
        }

        private func white(alpha: CGFloat) -> CGColor {
            let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            return CGColor(colorSpace: space, components: [1, 1, 1, min(max(alpha, 0), 1)]) ?? CGColor(gray: 1, alpha: alpha)
        }
    }

    private static func isFaintShape(_ node: SceneNode, palette: [String]) -> Bool {
        guard node.kind != .character, node.kind != .image else { return false }
        var alpha: CGFloat = 0
        if let fill = node.fill, let color = parseColor(fill, palette: palette) { alpha = max(alpha, color.a) }
        if let stroke = node.stroke, let color = parseColor(stroke, palette: palette) { alpha = max(alpha, color.a) }
        return alpha < 0.5
    }

    private static func isAlwaysTransparent(_ node: SceneNode) -> Bool {
        guard let track = node.anim.first(where: { $0.prop == "opacity" }) else { return false }
        var sawNumber = false
        for key in track.keys {
            if case let .number(value) = key.value {
                sawNumber = true
                if value > 0 { return false }
            }
        }
        return sawNumber
    }

    private static func objectOverlapFindings(in scene: SceneV1, input: Input, palette: [String],
                                              canvas: CGRect) -> [Finding] {
        struct Target {
            let en: String
            let vi: String
            let bounds: CGRect
            let members: [Int]
            let memberSet: Set<Int>
            let lastIndex: Int
            let minVisibleArea: CGFloat
            let figureGroup: Bool
        }
        let shapeKinds: Set<SceneNode.Kind> = [.rect, .ellipse, .poly, .path, .pixelGrid, .gradient]
        var targets: [Target] = []
        for (index, node) in scene.nodes.enumerated() where node.kind == .image || node.kind == .character {
            guard !isAlwaysTransparent(node),
                  let bounds = nodeBounds(node, input: input, palette: palette, canvas: canvas),
                  bounds.width > 0, bounds.height > 0 else { continue }
            let kind = node.kind == .image ? ("the image \(node.id)", "hình ảnh \(node.id)")
                                            : ("the character \(node.id)", "nhân vật \(node.id)")
            targets.append(Target(en: kind.0, vi: kind.1, bounds: bounds,
                                  members: [index], memberSet: [index], lastIndex: index,
                                  minVisibleArea: 0, figureGroup: false))
        }
        if scene.style == .review,
           let firstText = scene.nodes.firstIndex(where: { $0.kind == .text }) {
            var members: [Int] = []
            var boxes: [CGRect] = []
            for (index, node) in scene.nodes.enumerated() where index < firstText && shapeKinds.contains(node.kind) {
                guard let bounds = nodeBounds(node, input: input, palette: palette, canvas: canvas),
                      bounds.width > 0, bounds.height > 0,
                      bounds.width < canvas.width * 0.8, bounds.height < canvas.height * 0.8 else { continue }
                members.append(index)
                boxes.append(bounds)
            }
            if let box = unionBox(boxes), let last = members.max(), box.width > 0, box.height > 0 {
                targets.append(Target(en: "the hero product", vi: "sản phẩm chính", bounds: box,
                                      members: members, memberSet: Set(members), lastIndex: last,
                                      minVisibleArea: 0, figureGroup: false))
            }
        }
        // Large contiguous figures (for example the flat chef) are drawn as many shapes between
        // full-span background bands.
        var runMembers: [Int] = []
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
            targets.append(Target(en: "the figure group", vi: "nhóm hình nhân vật", bounds: box,
                                  members: runMembers, memberSet: Set(runMembers), lastIndex: runLast,
                                  minVisibleArea: 0.05, figureGroup: true))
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
            runMembers.append(index)
            runBoxes.append(bounds)
            runLast = index
        }
        flushFigure()
        guard !targets.isEmpty else { return [] }
        var result: [Finding] = []
        var reported = Set<Int>()
        let totalSamples = CGFloat(CoverageCanvas.samples * CoverageCanvas.samples)
        for target in targets {
            let region = target.bounds.intersection(canvas)
            guard region.width > 0, region.height > 0,
                  let raster = CoverageCanvas(region: region, canvas: canvas, palette: palette) else { continue }
            raster.clear()
            for member in target.members { raster.draw(scene.nodes[member], images: input.images) }
            let targetMask = raster.mask
            let targetCount = targetMask.reduce(0) { $0 + ($1 ? 1 : 0) }
            guard targetCount > 0 else { continue }
            if target.minVisibleArea > 0 {
                let cellArea = region.width * region.height / totalSamples
                if CGFloat(targetCount) * cellArea < canvas.width * canvas.height * target.minVisibleArea { continue }
            }
            for (index, node) in scene.nodes.enumerated() where index > target.lastIndex {
                guard node.kind != .text, node.kind != .particles,
                      !target.memberSet.contains(index), !reported.contains(index) else { continue }
                if let bounds = nodeBounds(node, input: input, palette: palette, canvas: canvas),
                   bounds.width >= canvas.width * 0.9 || bounds.height >= canvas.height * 0.9 { continue }
                if target.figureGroup, isFaintShape(node, palette: palette) { continue }
                raster.clear()
                raster.draw(node, images: input.images)
                let subjectMask = raster.mask
                var covered = 0
                for sample in targetMask.indices where targetMask[sample] && subjectMask[sample] { covered += 1 }
                if CGFloat(covered) / CGFloat(targetCount) > Policy.maxObjectOverlapFraction {
                    result.append(finding(.overlap, nodeID: node.id,
                                          en: "The node \(node.id) covers more than 30% of \(target.en).",
                                          vi: "Phần tử \(node.id) che khuất hơn 30% \(target.vi)."))
                    reported.insert(index)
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
