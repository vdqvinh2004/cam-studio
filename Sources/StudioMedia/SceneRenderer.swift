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
/// with `SceneCost` admission and the worker watchdog; the callback receives each node ID before
/// drawing and may throw to discard the frame. This stage is not the shot/export entry point.
/// Work not yet implemented is refused, not omitted.
enum SceneRenderer {
    static let width = 1080
    static let height = 1920

    // Overlapping Quartz paints changed antialiased edge pixels on macOS 27.0.1. Serialize one
    // paint at a time, not entire frames; keep deadline callbacks outside the lock.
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
                       assets: [MediaAdmission.Admitted] = [],
                       characters: [String: CharacterDefinition] = [:],
                       beforeNode: (String) throws -> Void = { _ in }) throws -> CGImage {
        try Task.checkCancellation()
        guard scene.nodes.count <= SceneLimits.maxNodes else {
            throw SceneDecodeError(reason: .tooManyNodes, path: "nodes")
        }
        guard scene.camera.isEmpty else { throw Issue.motionUnavailable }
        for node in scene.nodes {
            switch node.kind {
            case .rect, .gradient, .ellipse, .poly, .path, .pixelGrid, .particles, .image, .character: break
            case .text:
                guard input != nil else { throw Issue.unsupportedNode(.text) }
            }
            guard node.anim.isEmpty else { throw Issue.motionUnavailable }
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
        if let issue = SceneValidator.validate(scene, context: validation).issues.first {
            throw SceneDecodeError(reason: issue.reason, path: issue.path)
        }
        try Task.checkCancellation()
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw Issue.graphicsUnavailable }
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

        let photos = Dictionary(assets.map { ($0.asset.digest, $0) }, uniquingKeysWith: { _, latest in latest })
        let raster = Raster(context: context, space: space, width: CGFloat(w), height: CGFloat(h),
                            palette: scene.palette, input: input, language: language, assets: photos,
                            characters: characters)
        try paintLock.withLock {
            try Task.checkCancellation()
            try raster.gradient(in: raster.bounds, top: scene.background.top, bottom: scene.background.bottom)
        }
        for (index, node) in scene.nodes.enumerated() {
            try Task.checkCancellation()
            try beforeNode(node.id)
            try paintLock.withLock {
                try Task.checkCancellation()
                try raster.draw(node, at: "nodes[\(index)]")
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
        for effect in scene.effects {
            try Task.checkCancellation()
            try paintLock.withLock {
                frame = try SceneEffects.apply(effect, to: frame)
            }
        }
        return frame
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
        let assets: [String: MediaAdmission.Admitted]
        let characters: [String: CharacterDefinition]
        var bounds: CGRect { CGRect(x: 0, y: 0, width: width, height: height) }

        func draw(_ node: SceneNode, at field: String) throws {
            context.saveGState()
            defer { context.restoreGState() }
            let path: CGPath
            switch node.kind {
            case .rect:
                let box = try rect(node, at: field)
                let radius = min(CGFloat(node.radius ?? 0) * width, min(box.width, box.height) / 2)
                path = CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
            case .gradient:
                guard let top = node.top, let bottom = node.bottom else { throw missingGeometry(field) }
                try gradient(in: rect(node, at: field), top: top, bottom: bottom)
                return
            case .ellipse:
                guard let cx = node.cx, let cy = node.cy, let rx = node.rx, let ry = node.ry else {
                    throw missingGeometry(field)
                }
                let box = CGRect(x: (cx - rx) * width, y: (cy - ry) * height,
                                 width: 2 * rx * width, height: 2 * ry * height)
                path = CGPath(ellipseIn: box, transform: nil)
            case .poly:
                let polygon = CGMutablePath()
                polygon.addLines(between: (node.pts ?? []).map(point))
                polygon.closeSubpath()
                path = polygon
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
                path = curve
            case .text:
                guard let input, let slot = node.slot,
                      let text = input.resolve(slot, language: language) else {
                    throw SceneDecodeError(reason: .badReference, path: "\(field).slot")
                }
                guard let token = node.color else { throw missingGeometry("\(field).color") }
                let color = try color(token, at: "\(field).color")
                let layout = try SceneText.layout(text, for: node, canvas: bounds, color: color)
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

        func point(_ p: ScenePoint) -> CGPoint { CGPoint(x: p.x * width, y: p.y * height) }

        func rect(_ node: SceneNode, at field: String) throws -> CGRect {
            guard let x = node.x, let y = node.y, let w = node.w, let h = node.h else { throw missingGeometry(field) }
            return CGRect(x: x * width, y: y * height, width: w * width, height: h * height)
        }

        func image(_ node: SceneNode, at field: String) throws {
            let box = try rect(node, at: field)
            guard let digest = node.assetDigest, let admitted = assets[digest],
                  admitted.asset.kind == .photo else {
                throw SceneDecodeError(reason: .badReference, path: "\(field).assetDigest")
            }
            let photo: CGImage
            do {
                photo = try MediaAdmission.orientedPhoto(admitted.bytes)
            } catch {
                throw Issue.imageUnavailable(digest)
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
