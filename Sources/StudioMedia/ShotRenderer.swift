import CoreGraphics
import CoreText
import Foundation
import StudioCore

public enum ShotRenderer {
    public static let width = 1080
    public static let height = 1920
    static let colorSpace = CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB()
    static let canvas = CGRect(x: 0, y: 0, width: width, height: height)

    public enum Mode: Sendable { case photoAndNative, admittedVisuals }
    public enum Issue: Error, Equatable, Sendable {
        case invalidFrame, invalidTime, invalidVisual, missingPhoto, generatedVisualNotSelected, graphicsUnavailable
    }

    /// Guarded preview output: the final graded 1080 x 1920 image plus the requested normalized
    /// shot time and the zero-based frame sampled relative to the shot.
    public struct PreviewFrame: Sendable {
        public let image: CGImage
        public let time: Double
        public let frame: Int
    }

    public struct Prepared: Sendable {
        public let shot: Shot
        private let productName: String
        private let image: CGImage?
        private let illustrative: Bool
        private let scene: SceneRenderer.Prepared?

        fileprivate init(shot: Shot, productName: String, image: CGImage?, illustrative: Bool,
                         scene: SceneRenderer.Prepared? = nil) {
            self.shot = shot
            self.productName = productName
            self.image = image
            self.illustrative = illustrative
            self.scene = scene
        }

        public func frame(at frame: Int) throws -> CGImage {
            guard frame >= shot.range.start, frame < shot.range.end else { throw Issue.invalidFrame }
            if let scene {
                return try graded(renderScene(scene, at: frame))
            }
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
                throw Issue.graphicsUnavailable
            }
            try draw(frame: frame, in: context)
            guard let image = context.makeImage() else { throw Issue.graphicsUnavailable }
            return image
        }

        var isStillScene: Bool { scene?.isStill == true }

        private func renderScene(_ state: SceneRenderer.Prepared, at frame: Int) throws -> CGImage {
            try state.render(at: sceneTime(at: frame))
        }

        /// Guarded one-frame preview for `render preview`: map the normalized shot time to the
        /// nearest actual frame (ties toward later, single-frame shot uses 0), then draw through
        /// the production shot clock and grade path.
        public func previewFrame(time: Double = 0.5,
                                 shotClock: SceneDeadline.ShotClock = SceneDeadline.ShotClock()) async throws -> PreviewFrame {
            try Task.checkCancellation()
            guard time.isFinite, (0...1).contains(time) else { throw Issue.invalidTime }
            guard scene != nil else { throw Issue.invalidVisual }
            let count = shot.range.end - shot.range.start
            let relative = count <= 1 ? 0 : Int((time * Double(count - 1)).rounded())
            let image = try await guardedSceneImage(at: shot.range.start + relative, shotClock: shotClock)
            try Task.checkCancellation()
            let graded = try graded(image)
            try Task.checkCancellation()
            return PreviewFrame(image: graded, time: time, frame: relative)
        }

        /// Production frame path: pre-draw cost gate and cooperative deadline/watchdog with the live clock.
        func guardedSceneImage(at frame: Int, shotClock: SceneDeadline.ShotClock) async throws -> CGImage {
            guard frame >= shot.range.start, frame < shot.range.end else { throw Issue.invalidFrame }
            guard let state = scene else { throw Issue.invalidVisual }
            let time = sceneTime(at: frame)
            return try await SceneDeadline.runFrame(scene: state.scene, shot: shotClock) { checkpoint in
                try autoreleasepool {
                    try state.render(at: time, beforeNode: { id in try checkpoint.beginNode(id) },
                                     beforeEffect: { kind in try checkpoint.beginEffect(kind) })
                }
            }
        }

        private func sceneTime(at frame: Int) -> Double {
            let count = shot.range.end - shot.range.start
            return count <= 1 ? 0 : Double(frame - shot.range.start) / Double(count - 1)
        }

        private func graded(_ image: CGImage) throws -> CGImage {
            guard shot.visual.grade != .neutral else { return image }
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: colorSpace,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
                throw Issue.graphicsUnavailable
            }
            context.draw(image, in: canvas)
            drawGrade(in: context)
            guard let graded = context.makeImage() else { throw Issue.graphicsUnavailable }
            return graded
        }

        func drawSceneImage(_ image: CGImage, in context: CGContext) {
            context.saveGState()
            context.draw(image, in: canvas)
            drawGrade(in: context)
            context.restoreGState()
        }

        func draw(frame: Int, in context: CGContext) throws {
            guard frame >= shot.range.start, frame < shot.range.end else { throw Issue.invalidFrame }
            if let scene {
                drawSceneImage(try renderScene(scene, at: frame), in: context)
                return
            }
            let colors: (CGFloat, CGFloat, CGFloat) = switch shot.visual.palette {
            case .neutral: (0.14, 0.17, 0.21)
            case .warm: (0.31, 0.17, 0.10)
            case .cool: (0.09, 0.22, 0.31)
            }
            context.setFillColor(red: colors.0, green: colors.1, blue: colors.2, alpha: 1)
            context.fill(canvas)
            if shot.visual.layers.contains(.accent) {
                context.setFillColor(red: 0.97, green: 0.61, blue: 0.30, alpha: 1)
                if image == nil { context.fillEllipse(in: CGRect(x: 380, y: 950, width: 320, height: 320)) }
                context.fill(CGRect(x: 110, y: 415, width: 120, height: 10))
            }
            if let image {
                // Keep the whole product visible. Motion never cuts off labels at an image edge.
                let slot = CGRect(x: 72, y: 510, width: 936, height: 1210)
                let pose = camera(at: frame - shot.range.start)
                let fit = min(slot.width / CGFloat(image.width), slot.height / CGFloat(image.height))
                let scale = min(fit, fit * 0.80 * pose.scale)
                let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
                let x = min(slot.maxX - w, max(slot.minX, slot.midX - w / 2 + pose.x * canvas.width))
                let y = min(slot.maxY - h, max(slot.minY, slot.midY - h / 2 + pose.y * canvas.height))
                context.interpolationQuality = .high
                context.draw(image, in: CGRect(x: x, y: y, width: w, height: h))
            }
            switch shot.visual.grade {
            case .darker:
                context.setFillColor(gray: 0, alpha: 0.22)
                context.fill(canvas)
            case .brighter:
                context.setFillColor(gray: 1, alpha: 0.12)
                context.fill(canvas)
            case .neutral: break
            }
            if shot.visual.layers.contains(.productName) {
                drawText(productName, size: 72, y: image == nil ? 700 : 390, in: context)
            }
            if illustrative {
                drawText("Illustration · Hình minh họa", size: 32, y: 135, in: context)
            }
        }

        private func drawGrade(in context: CGContext) {
            switch shot.visual.grade {
            case .darker:
                context.setFillColor(gray: 0, alpha: 0.22)
                context.fill(canvas)
            case .brighter:
                context.setFillColor(gray: 1, alpha: 0.12)
                context.fill(canvas)
            case .neutral:
                break
            }
        }

        private func camera(at frame: Int) -> CameraKeyframe {
            let keys = shot.visual.keyframes
            guard let first = keys.first, let last = keys.last else { return .init(frame: frame) }
            if frame <= first.frame { return first }
            guard let next = keys.firstIndex(where: { $0.frame >= frame }) else { return last }
            let a = keys[next - 1], b = keys[next]
            let t = Double(frame - a.frame) / Double(b.frame - a.frame)
            return .init(frame: frame, scale: a.scale + (b.scale - a.scale) * t,
                         x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
        }

        private func drawText(_ text: String, size: CGFloat, y: CGFloat, in context: CGContext) {
            let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil)
                ?? CTFontCreateWithName("Helvetica Neue" as CFString, size, nil)
            let attributes: [NSAttributedString.Key: Any] = [
                .init(kCTFontAttributeName as String): font,
                .init(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
            let bounds = CTLineGetTypographicBounds(line, nil, nil, nil)
            context.saveGState()
            context.translateBy(x: 110, y: y)
            let fit = min(1, 860 / max(1, bounds))
            context.scaleBy(x: fit, y: fit)
            context.textMatrix = .identity
            context.textPosition = .zero
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }

    public static func prepare(_ shot: Shot, productName: String, assets: [MediaAdmission.Admitted],
                               mode: Mode,
                               language: EditionLanguage = .en,
                               lines: [String: LocalizedText] = [:],
                               facts: [String: LocalizedText] = [:],
                               characters: [String: CharacterDefinition] = [:],
                               localizedProductName: LocalizedText? = nil) throws -> Prepared {
        let photo = try checkedPhoto(for: shot, productName: productName, assets: assets, mode: mode)
        if shot.visual.template == .scene {
            guard shot.visual.layers.count == 1,
                  case let .scene(scene)? = shot.visual.layers.first else { throw Issue.invalidVisual }
            let input = SceneText.Input(productName: localizedProductName ?? LocalizedText(en: productName, vi: productName),
                                        lines: lines, facts: facts)
            let renderer = try SceneRenderer.Prepared(scene, input: input, language: language,
                                                      assets: assets, characters: characters)
            return Prepared(shot: shot, productName: productName, image: nil, illustrative: false, scene: renderer)
        }
        let image = try photo.map { try MediaAdmission.orientedPhoto($0.asset.bytes) }
        return Prepared(shot: shot, productName: productName, image: image, illustrative: photo?.illustrative ?? false)
    }

    static func checkedPhoto(for shot: Shot, productName: String, assets: [MediaAdmission.Admitted],
                             mode: Mode) throws -> (asset: MediaAdmission.Admitted, illustrative: Bool)? {
        guard shot.range.start >= 0, shot.range.start < shot.range.end, shot.range.end <= Episode.frameCount,
              !productName.isEmpty, productName.utf8.count <= 256, !productName.contains(where: \.isNewline),
              (1...3).contains(shot.visual.layers.count), shot.visual.keyframes.count <= 16,
              shot.visual.layers.filter({ $0 == .accent }).count <= 1,
              shot.visual.layers.filter({ $0 == .productName }).count <= 1 else { throw Issue.invalidVisual }
        var last = -1
        for key in shot.visual.keyframes {
            guard key.frame > last, key.frame < shot.range.end - shot.range.start, (0.25...4).contains(key.scale),
                  (-1...1).contains(key.x), (-1...1).contains(key.y) else { throw Issue.invalidVisual }
            last = key.frame
        }
        let photos = shot.visual.layers.compactMap { layer -> PhotoLayer? in
            if case let .photo(photo) = layer { return photo }
            return nil
        }
        guard photos.count == (shot.visual.template == .photoMotion ? 1 : 0) else { throw Issue.invalidVisual }
        guard let photo = photos.first else { return nil }
        let matches = assets.filter { $0.asset.digest == photo.assetDigest && $0.asset.kind == .photo }
        guard matches.count == 1, let source = matches.first else { throw Issue.missingPhoto }
        try source.requireExportRights()
        if case .generated = source.asset.provenance.origin {
            guard mode == .admittedVisuals else { throw Issue.generatedVisualNotSelected }
            guard photo.illustrative else { throw Issue.invalidVisual }
        }
        return (source, photo.illustrative)
    }
}
