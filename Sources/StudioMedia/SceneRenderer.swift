import CoreGraphics
import CoreText
import Foundation
import StudioCore

/// T025/T026 raster stage: static SceneV1 shapes, edition text slots and admitted-photo images in
/// array order, sRGB, y down. The surface is in raster pixels (`Raster.point`, `rect`, `color`
/// resolve normalized geometry and palette refs; `SceneText` resolves slots and fits text).
/// Extend the node switch for T027 pixelGrid/particles (seed from the node). T060 draws the
/// `character` node through `CharacterRig.Geometry.draw` in y-down bounds using approved canon.
/// Isolate each node's graphics state. Apply `SceneMotion` before drawing that node, and T027
/// effects in order after nearest upscale, with a checkpoint between effects. T041 wraps this stage
/// with `SceneCost` admission and the worker watchdog; `beforeNode`/`beforeEffect` callbacks run
/// before each draw and may throw to discard the frame. Production render/export/accept paths run
/// this through `ShotRenderer.Prepared.guardedSceneImage` and `PortraitMovie.FrameSource`.
/// Work not yet implemented is refused, not omitted.
enum SceneRenderer {
    static let width = 1080
    static let height = 1920
    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)

    // Overlapping Quartz paints changed antialiased edge pixels on macOS 27.0.1. Guard scene
    // paints, not Core Image filters or integer-pixel overlays; keep deadline callbacks outside.
    private static let paintLock = NSLock()

    enum Issue: Error, Equatable {
        case graphicsUnavailable
        case unsupportedNode(SceneNode.Kind)
        case effectsUnavailable
        case motionUnavailable
        case imageUnavailable(String)
    }

    static func render(_ scene: SceneV1, input: SceneText.Input? = nil,
                       language: EditionLanguage = .en,
                       time: Double = 0,
                       assets: [MediaAdmission.Admitted] = [],
                       characters: [String: CharacterDefinition] = [:],
                       beforeNode: (String) throws -> Void = { _ in },
                       beforeEffect: (String) throws -> Void = { _ in }) throws -> CGImage {
        try Prepared(scene, input: input, language: language, assets: assets, characters: characters)
            .render(at: time, beforeNode: beforeNode, beforeEffect: beforeEffect)
    }

    /// Validation is tied to this immutable scene and its exact edition and admission inputs.
    struct Prepared: Sendable {
        let scene: SceneV1
        let isStill: Bool
        private let input: SceneText.Input?
        private let language: EditionLanguage
        private let assets: [MediaAdmission.Admitted]
        private let characters: [String: CharacterDefinition]
        private let cache = RenderCache()

        init(_ scene: SceneV1, input: SceneText.Input?, language: EditionLanguage,
             assets: [MediaAdmission.Admitted], characters: [String: CharacterDefinition]) throws {
            try SceneRenderer.validate(scene, input: input, language: language, assets: assets, characters: characters)
            self.scene = scene
            isStill = scene.camera.isEmpty && scene.nodes.allSatisfy { $0.anim.isEmpty }
            self.input = input
            self.language = language
            self.assets = assets
            self.characters = characters
        }

        func render(at time: Double, beforeNode: (String) throws -> Void = { _ in },
                    beforeEffect: (String) throws -> Void = { _ in }) throws -> CGImage {
            try SceneRenderer.draw(scene, input: input, language: language, at: time, assets: assets,
                                   characters: characters, cache: cache,
                                   beforeNode: beforeNode, beforeEffect: beforeEffect)
        }
    }

    /// Scene-local immutable render products: background pixels, static node paths and static
    /// text layouts. CGPaths and CTLines are immutable once built; the lock only guards first fill.
    private final class RenderCache: @unchecked Sendable {
        struct Background {
            let data: Data
            let bytesPerRow: Int
        }

        private let lock = NSLock()
        private var background: Background?
        private var paths: [Int: CGPath] = [:]
        private var layouts: [Int: SceneText.Layout] = [:]

        func cachedBackground() -> Background? {
            lock.withLock { background }
        }

        func storeBackground(_ value: Background) {
            lock.withLock { if background == nil { background = value } }
        }

        func path(_ index: Int) -> CGPath? {
            lock.withLock { paths[index] }
        }

        func storePath(_ value: CGPath, at index: Int) {
            lock.withLock { if paths[index] == nil { paths[index] = value } }
        }

        func layout(_ index: Int) -> SceneText.Layout? {
            lock.withLock { layouts[index] }
        }

        func storeLayout(_ value: SceneText.Layout, at index: Int) {
            lock.withLock { if layouts[index] == nil { layouts[index] = value } }
        }
    }

    private static func validate(_ scene: SceneV1, input: SceneText.Input?, language: EditionLanguage,
                                 assets: [MediaAdmission.Admitted], characters: [String: CharacterDefinition]) throws {
        try Task.checkCancellation()
        guard scene.nodes.count <= SceneLimits.maxNodes else {
            throw SceneDecodeError(reason: .tooManyNodes, path: "nodes")
        }
        for node in scene.nodes {
            switch node.kind {
            case .rect, .gradient, .ellipse, .poly, .path, .pixelGrid, .particles, .image, .character: break
            case .text:
                guard input != nil else { throw Issue.unsupportedNode(.text) }
            }
        }
        var assetInfo: [String: SceneValidationContext.AssetInfo] = [:]
        for admitted in assets {
            assetInfo[admitted.asset.digest] = .init(
                kind: admitted.asset.kind.rawValue,
                exportUse: admitted.asset.exportUse == .cleared ? "cleared" : "pending")
        }
        let validation = SceneValidationContext(
            lines: input.map { Array($0.lines.keys) } ?? [],
            facts: input.map { Array($0.facts.keys) } ?? [],
            characters: characters.mapValues { .init(poses: $0.poses, expressions: $0.expressions) },
            assets: assetInfo,
            productName: input?.productName[language],
            lineTexts: input?.lines,
            factTexts: input?.facts)
        if let issue = SceneValidator.validate(scene, context: validation, mode: .export).issues.first {
            throw SceneDecodeError(reason: issue.reason, path: issue.path)
        }
    }

    private static func draw(_ scene: SceneV1, input: SceneText.Input?, language: EditionLanguage, at time: Double,
                             assets: [MediaAdmission.Admitted], characters: [String: CharacterDefinition],
                             cache: RenderCache,
                             beforeNode: (String) throws -> Void, beforeEffect: (String) throws -> Void) throws -> CGImage {
        try Task.checkCancellation()
        let preparedPhotos = try preparePhotos(for: scene, at: time, assets: assets)
        guard let space = colorSpace else { throw Issue.graphicsUnavailable }
        let w = scene.lowres?[0] ?? width
        let h = scene.lowres?[1] ?? height
        let context = try bitmap(width: w, height: h, space: space)
        context.translateBy(x: 0, y: CGFloat(h))
        context.scaleBy(x: 1, y: -1)
        if scene.lowres != nil {
            context.setAllowsAntialiasing(false)
            context.setShouldAntialias(false)
            context.interpolationQuality = .none
        }

        let raster = Raster(context: context, space: space, width: CGFloat(w), height: CGFloat(h),
                            palette: scene.palette, input: input, language: language, photos: preparedPhotos,
                            characters: characters, scene: scene, time: time, cache: cache)
        let backgroundBytes = context.bytesPerRow * h
        if let background = cache.cachedBackground(), background.bytesPerRow == context.bytesPerRow,
           let destination = context.data {
            _ = background.data.withUnsafeBytes { bytes in
                memcpy(destination, bytes.baseAddress!, backgroundBytes)
            }
        } else {
            try paintLock.withLock {
                try Task.checkCancellation()
                if let background = cache.cachedBackground(), background.bytesPerRow == context.bytesPerRow,
                   let destination = context.data {
                    _ = background.data.withUnsafeBytes { bytes in
                        memcpy(destination, bytes.baseAddress!, backgroundBytes)
                    }
                } else {
                    try raster.gradient(in: raster.bounds, top: scene.background.top, bottom: scene.background.bottom)
                    if let source = context.data {
                        cache.storeBackground(.init(data: Data(bytes: source, count: backgroundBytes),
                                                    bytesPerRow: context.bytesPerRow))
                    }
                }
            }
        }
        for (index, node) in scene.nodes.enumerated() {
            try Task.checkCancellation()
            try beforeNode(node.id)
            try paintLock.withLock {
                try Task.checkCancellation()
                try raster.draw(node, at: "nodes[\(index)]", index: index)
            }
        }
        try Task.checkCancellation()
        guard var frame = context.makeImage() else { throw Issue.graphicsUnavailable }
        if scene.lowres != nil {
            let enlarged = try bitmap(width: width, height: height, space: space)
            enlarged.interpolationQuality = .none
            enlarged.draw(frame, in: CGRect(x: 0, y: 0, width: width, height: height))
            guard let image = enlarged.makeImage() else { throw Issue.graphicsUnavailable }
            frame = image
        }
        try Task.checkCancellation()
        var effectIndex = scene.effects.startIndex
        return try SceneEffects.apply(scene.effects, to: frame) {
            try Task.checkCancellation()
            let effect = scene.effects[effectIndex]
            effectIndex += 1
            try beforeEffect(effect.kind.rawValue)
        }
    }

    /// Decode each referenced photo once before the node loop, bounded to the pixels its nodes
    /// can sample so tiny views of large photos do not repeat full decodes.
    static func preparePhotos(for scene: SceneV1, at time: Double,
                              assets: [MediaAdmission.Admitted]) throws -> [String: CGImage] {
        let admitted = Dictionary(assets.map { ($0.asset.digest, $0) }, uniquingKeysWith: { _, latest in latest })
        var aspects: [String: Double] = [:]
        var required: [String: Double] = [:]
        for (index, node) in scene.nodes.enumerated() where node.kind == .image {
            guard let digest = node.assetDigest, let photo = admitted[digest], photo.asset.kind == .photo else {
                throw SceneDecodeError(reason: .badReference, path: "nodes[\(index)].assetDigest")
            }
            let aspect: Double
            if let cached = aspects[digest] {
                aspect = cached
            } else {
                do { aspect = try MediaAdmission.photoAspectRatio(photo.bytes) }
                catch { throw Issue.imageUnavailable(digest) }
                aspects[digest] = aspect
            }
            let values = SceneMotion.values(for: node, at: time, palette: scene.palette)
            func number(_ prop: String) -> Double? {
                if case let .number(value)? = values[prop], value.isFinite { return value }
                return nil
            }
            var widthFraction = node.w ?? 0
            var heightFraction = node.h ?? 0
            if let width = number("w") { widthFraction = width }
            if let height = number("h") { heightFraction = height }
            if let size = number("size") {
                if number("w") == nil { widthFraction = size }
                if number("h") == nil { heightFraction = size }
            }
            let transform = abs(number("scale") ?? 1)
                * abs(SceneMotion.camera(in: scene, at: time, depth: node.depth).scale)
            var boxWidth = max(0, widthFraction) * Double(width) * transform
            var boxHeight = max(0, heightFraction) * Double(height) * transform
            if abs(number("rotation") ?? 0) > 0 {
                let diagonal = (boxWidth * boxWidth + boxHeight * boxHeight).squareRoot()
                boxWidth = diagonal
                boxHeight = diagonal
            }
            let boxAspect = boxHeight > 0 ? boxWidth / boxHeight : aspect
            let needed: Double
            if (node.fit ?? .cover) == .cover {
                needed = aspect > boxAspect ? max(boxHeight, boxHeight * aspect)
                                           : max(boxWidth, boxWidth / aspect)
            } else {
                needed = aspect > boxAspect ? max(boxWidth, boxWidth / aspect)
                                           : max(boxHeight, boxHeight * aspect)
            }
            required[digest] = max(required[digest] ?? 0, needed)
        }
        var result: [String: CGImage] = [:]
        for digest in required.keys.sorted() {
            try Task.checkCancellation()
            guard let photo = admitted[digest] else {
                throw SceneDecodeError(reason: .badReference, path: "nodes")
            }
            let pixels = Int(max(1, (required[digest] ?? 1).rounded(.up)))
            do { result[digest] = try MediaAdmission.preparedPhoto(photo.bytes, maxPixelSize: pixels) }
            catch { throw Issue.imageUnavailable(digest) }
        }
        return result
    }

    /// T041 hook: the cost gate and worker watchdog run this stage through SceneDeadline.
    static func renderFrame(_ scene: SceneV1, input: SceneText.Input? = nil,
                            language: EditionLanguage = .en,
                            assets: [MediaAdmission.Admitted] = [],
                            allowances: SceneDeadline.Allowances = SceneDeadline.Policy.allowances,
                            shot: SceneDeadline.ShotClock? = nil) async throws -> CGImage {
        try await SceneDeadline.runFrame(scene: scene, allowances: allowances, shot: shot) { checkpoint in
            try render(scene, input: input, language: language, assets: assets,
                       beforeNode: { id in try checkpoint.beginNode(id) },
                       beforeEffect: { kind in try checkpoint.beginEffect(kind) })
        }
    }

    private static func bitmap(width: Int, height: Int, space: CGColorSpace) throws -> CGContext {
        let rgba = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: rgba) else {
            throw Issue.graphicsUnavailable
        }
        return context
    }

    private struct Raster {
        let context: CGContext
        let space: CGColorSpace
        let width: CGFloat
        let height: CGFloat
        let palette: [String]
        let input: SceneText.Input?
        let language: EditionLanguage
        let photos: [String: CGImage]
        let characters: [String: CharacterDefinition]
        let scene: SceneV1
        let time: Double
        let cache: RenderCache
        var bounds: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }

        func draw(_ original: SceneNode, at field: String, index: Int) throws {
            context.saveGState()
            defer { context.restoreGState() }
            let isStatic = original.anim.isEmpty
            let values = isStatic ? [:] : SceneMotion.values(for: original, at: time, palette: palette)
            let node = isStatic ? original : SceneMotion.resolved(original, values: values)
            let camera = SceneMotion.camera(in: scene, at: time, depth: original.depth)
            if camera.scale != 1 || camera.x != 0 || camera.y != 0 {
                context.translateBy(x: width / 2 + CGFloat(camera.x) * width,
                                    y: height / 2 + CGFloat(camera.y) * height)
                context.scaleBy(x: CGFloat(camera.scale), y: CGFloat(camera.scale))
                context.translateBy(x: -width / 2, y: -height / 2)
            }
            let opacity = number(values, "opacity") ?? 1
            if opacity <= 0 { return }
            if opacity != 1 { context.setAlpha(CGFloat(min(max(opacity, 0), 1))) }
            let rotation = number(values, "rotation") ?? 0
            let scale = number(values, "scale") ?? 1
            if rotation != 0 || scale != 1 {
                let center = center(of: node)
                context.translateBy(x: center.x, y: center.y)
                context.rotate(by: CGFloat(rotation))
                context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
                context.translateBy(x: -center.x, y: -center.y)
            }
            let path: CGPath
            switch node.kind {
            case .rect, .ellipse, .poly, .path:
                if isStatic, let cached = cache.path(index) {
                    path = cached
                } else {
                    path = try shapePath(node, at: field)
                    if isStatic { cache.storePath(path, at: index) }
                }
            case .gradient:
                guard let top = node.top, let bottom = node.bottom else { throw missingGeometry(field) }
                try gradient(in: rect(node, at: field), top: top, bottom: bottom)
                return
            case .text:
                guard let input, let slot = node.slot,
                      let text = input.resolve(slot, language: language) else {
                    throw SceneDecodeError(reason: .badReference, path: "\(field).slot")
                }
                guard let token = node.color else { throw missingGeometry("\(field).color") }
                let color = try color(token, at: "\(field).color")
                let layout: SceneText.Layout
                if isStatic, let cached = cache.layout(index) {
                    layout = cached
                } else {
                    layout = try SceneText.layout(text, for: node, canvas: bounds, color: color)
                    if isStatic { cache.storeLayout(layout, at: index) }
                }
                context.saveGState()
                context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                context.textPosition = layout.origin
                CTLineDraw(layout.line, context)
                context.restoreGState()
                return
            case .image:
                try image(node, at: field)
                return
            case .pixelGrid:
                try SceneEffects.drawPixelGrid(node, in: context, width: width, height: height, at: field) {
                    try color($0, at: "\(field).colors")
                }
                return
            case .particles:
                try SceneEffects.drawParticles(node, in: context, width: width, height: height) {
                    try color($0, at: "\(field).color")
                }
                return
            case .character:
                try drawCharacter(node, at: field)
                return
            }

            let fill = try node.fill.map { try color($0, at: "\(field).fill") }
            let lineWidth = CGFloat(node.strokeW ?? 0.004) * width
            let stroke = lineWidth > 0 ? try node.stroke.map { try color($0, at: "\(field).stroke") } : nil
            guard fill != nil || stroke != nil else { return }
            context.beginPath()
            context.addPath(path)
            if let fill { context.setFillColor(fill) }
            if let stroke {
                context.setStrokeColor(stroke)
                context.setLineWidth(lineWidth)
                context.setLineCap(.round)
                context.setLineJoin(.round)
            }
            context.drawPath(using: fill == nil ? .stroke : (stroke == nil ? .fill : .fillStroke))
        }

        private func shapePath(_ node: SceneNode, at field: String) throws -> CGPath {
            switch node.kind {
            case .rect:
                let box = try rect(node, at: field)
                let radius = min(CGFloat(node.radius ?? 0) * width, min(box.width, box.height) / 2)
                return CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
            case .ellipse:
                guard let cx = node.cx, let cy = node.cy, let rx = node.rx, let ry = node.ry else {
                    throw missingGeometry(field)
                }
                let box = CGRect(x: (cx - rx) * width, y: (cy - ry) * height,
                                 width: 2 * rx * width, height: 2 * ry * height)
                return CGPath(ellipseIn: box, transform: nil)
            case .poly:
                let polygon = CGMutablePath()
                polygon.addLines(between: (node.pts ?? []).map(point))
                polygon.closeSubpath()
                return polygon
            case .path:
                let curve = CGMutablePath()
                for command in node.d ?? [] {
                    switch command {
                    case let .move(p): curve.move(to: point(p))
                    case let .line(p): curve.addLine(to: point(p))
                    case let .quad(c, p): curve.addQuadCurve(to: point(p), control: point(c))
                    case let .curve(c1, c2, p): curve.addCurve(to: point(p), control1: point(c1), control2: point(c2))
                    case .close: curve.closeSubpath()
                    }
                }
                return curve
            default:
                throw missingGeometry(field)
            }
        }

        /// Top-left placement in canvas fractions; `size` is the rig box width as a fraction of canvas
        /// width, with the 240 x 320 rig aspect preserved (height = 4/3 width).
        private func drawCharacter(_ node: SceneNode, at field: String) throws {
            guard let ref = node.ref, let definition = characters[ref] else {
                throw SceneDecodeError(reason: .badReference, path: "\(field).ref")
            }
            guard let pose = node.pose, let expression = node.expression,
                  let x = node.x, let y = node.y, let size = node.size, size.isFinite, size > 0 else {
                throw missingGeometry(field)
            }
            let geometry = try CharacterRig(definition: definition).geometry(pose: pose, expression: expression)
            let boxWidth = CGFloat(size) * width
            let box = CGRect(x: CGFloat(x) * width, y: CGFloat(y) * height,
                             width: boxWidth, height: boxWidth * 320 / 240)
            geometry.draw(in: context, bounds: box)
        }

        private func number(_ values: [String: SceneAnimationValue], _ prop: String) -> Double? {
            guard case let .number(value)? = values[prop], value.isFinite else { return nil }
            return value
        }

        private func center(of node: SceneNode) -> CGPoint {
            switch node.kind {
            case .ellipse:
                return CGPoint(x: (node.cx ?? 0) * width, y: (node.cy ?? 0) * height)
            case .text, .character:
                return CGPoint(x: (node.x ?? 0) * width, y: (node.y ?? 0) * height)
            case .poly:
                let points = node.pts ?? []
                guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
                      let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else {
                    return CGPoint(x: width / 2, y: height / 2)
                }
                return CGPoint(x: CGFloat((minX + maxX) / 2) * width, y: CGFloat((minY + maxY) / 2) * height)
            case .path:
                var xs: [Double] = [], ys: [Double] = []
                for command in node.d ?? [] {
                    switch command {
                    case let .move(p), let .line(p):
                        xs.append(p.x); ys.append(p.y)
                    case let .quad(control, p):
                        xs.append(control.x); xs.append(p.x); ys.append(control.y); ys.append(p.y)
                    case let .curve(c1, c2, p):
                        xs.append(c1.x); xs.append(c2.x); xs.append(p.x)
                        ys.append(c1.y); ys.append(c2.y); ys.append(p.y)
                    case .close:
                        break
                    }
                }
                guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else {
                    return CGPoint(x: width / 2, y: height / 2)
                }
                return CGPoint(x: CGFloat((minX + maxX) / 2) * width, y: CGFloat((minY + maxY) / 2) * height)
            case .particles:
                let x = node.x ?? 0, y = node.y ?? 0, w = node.w ?? 1, h = node.h ?? 1
                return CGPoint(x: CGFloat(x + w / 2) * width, y: CGFloat(y + h / 2) * height)
            default:
                let x = node.x ?? 0, y = node.y ?? 0, w = node.w ?? 1, h = node.h ?? 1
                return CGPoint(x: CGFloat(x + w / 2) * width, y: CGFloat(y + h / 2) * height)
            }
        }

        func point(_ p: ScenePoint) -> CGPoint { CGPoint(x: p.x * width, y: p.y * height) }

        func rect(_ node: SceneNode, at field: String) throws -> CGRect {
            guard let x = node.x, let y = node.y, let w = node.w, let h = node.h else { throw missingGeometry(field) }
            return CGRect(x: x * width, y: y * height, width: w * width, height: h * height)
        }

        func image(_ node: SceneNode, at field: String) throws {
            let box = try rect(node, at: field)
            guard let digest = node.assetDigest, let photo = photos[digest] else {
                throw SceneDecodeError(reason: .badReference, path: "\(field).assetDigest")
            }
            guard photo.width > 0, photo.height > 0, box.width > 0, box.height > 0 else { return }
            let scale = (node.fit ?? .cover) == .cover
                ? max(box.width / CGFloat(photo.width), box.height / CGFloat(photo.height))
                : min(box.width / CGFloat(photo.width), box.height / CGFloat(photo.height))
            let w = CGFloat(photo.width) * scale
            let h = CGFloat(photo.height) * scale
            let target = CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
            context.saveGState()
            context.clip(to: box)
            context.interpolationQuality = .high
            context.translateBy(x: target.minX, y: target.maxY)
            context.scaleBy(x: 1, y: -1)
            context.draw(photo, in: CGRect(x: 0, y: 0, width: target.width, height: target.height))
            context.restoreGState()
        }

        func gradient(in box: CGRect, top: String, bottom: String) throws {
            let colors = try [color(top, at: "top"), color(bottom, at: "bottom")]
            guard let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil) else {
                throw Issue.graphicsUnavailable
            }
            context.saveGState()
            defer { context.restoreGState() }
            context.clip(to: box)
            context.drawLinearGradient(gradient, start: CGPoint(x: box.midX, y: box.minY),
                                       end: CGPoint(x: box.midX, y: box.maxY), options: [])
        }

        func color(_ token: String, at field: String) throws -> CGColor {
            let hex: String
            if token.first == "p" {
                guard let index = Int(token.dropFirst()), palette.indices.contains(index) else {
                    throw SceneDecodeError(reason: .badReference, path: field)
                }
                hex = palette[index]
            } else {
                hex = token
            }
            let length = hex.utf8.count
            guard hex.first == "#", length == 7 || length == 9, let packed = UInt32(hex.dropFirst(), radix: 16) else {
                throw SceneDecodeError(reason: .badColor, path: field)
            }
            let rgba = length == 7 ? (packed << 8) | 0xFF : packed
            func channel(_ shift: Int) -> CGFloat { CGFloat((rgba >> shift) & 0xFF) / 255 }
            return CGColor(srgbRed: channel(24), green: channel(16), blue: channel(8), alpha: channel(0))
        }

        private func missingGeometry(_ field: String) -> SceneDecodeError {
            .init(reason: .badNumber, path: field)
        }
    }
}
