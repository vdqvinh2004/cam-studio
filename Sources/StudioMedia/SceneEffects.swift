import CoreGraphics
import CoreImage
import Foundation
import StudioCore
import Synchronization

/// T027 pixel grids, seeded particles and the R-06 effect path: default Core Image GPU context,
/// with scanlines and grain drawn deterministically into an sRGB bitmap.
enum SceneEffects {
    static let defaultContext = CIContext()

    enum Issue: Error, Equatable {
        case graphicsUnavailable
        case effectUnavailable
    }

    private struct LCG {
        var state: UInt64

        mutating func next() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 11) / Double(1 << 53)
        }
    }

    static func drawPixelGrid(_ node: SceneNode, in context: CGContext,
                              width: CGFloat, height: CGFloat, at field: String,
                              color: (String) throws -> CGColor) throws {
        guard let rows = node.rows, let first = rows.first, !first.isEmpty, let colors = node.colors else {
            throw SceneDecodeError(reason: .gridTooLarge, path: "\(field).rows")
        }
        let originX = CGFloat(node.x ?? 0) * width
        let originY = CGFloat(node.y ?? 0) * height
        let columns = first.count
        let cell = CGFloat(node.w ?? 0.1) * width / CGFloat(columns)
        let columnEdges = (0...columns).map { (originX + CGFloat($0) * cell).rounded() }
        let rowEdges = (0...rows.count).map { (originY + CGFloat($0) * cell).rounded() }
        for (rowIndex, row) in rows.enumerated() {
            for (columnIndex, character) in row.enumerated() {
                guard let token = colors[String(character)] else { continue }
                let left = columnEdges[columnIndex]
                let right = columnEdges[columnIndex + 1]
                let top = rowEdges[rowIndex]
                let bottom = rowEdges[rowIndex + 1]
                guard right > left, bottom > top else { continue }
                context.setFillColor(try color(token))
                context.fill(CGRect(x: left, y: top, width: right - left, height: bottom - top))
            }
        }
    }

    static func drawParticles(_ node: SceneNode, in context: CGContext,
                              width: CGFloat, height: CGFloat,
                              color: (String) throws -> CGColor) throws {
        var rng = LCG(state: UInt64(truncatingIfNeeded: node.seed ?? 0) &+ 1)
        context.setFillColor(try color(node.color ?? "#FFFFFF"))
        let count = max(0, node.count ?? 0)
        let size = CGFloat(node.size ?? 0.004) * width
        let originX = CGFloat(node.x ?? 0) * width
        let originY = CGFloat(node.y ?? 0) * height
        let regionWidth = CGFloat(node.w ?? 1) * width
        let regionHeight = CGFloat(node.h ?? 1) * height
        for _ in 0..<count {
            let diameter = size * CGFloat(0.5 + rng.next())
            let x = originX + CGFloat(rng.next()) * regionWidth
            let y = originY + CGFloat(rng.next()) * regionHeight
            context.fillEllipse(in: CGRect(x: x, y: y, width: diameter, height: diameter))
        }
    }

    private static func applyFilter(_ effect: SceneEffect, to image: CGImage, context: CIContext) throws -> CGImage {
        let input = CIImage(cgImage: image)
        let amount = effect.amount ?? 0.3
        let output: CIImage
        switch effect.kind {
        case .vignette:
            output = input.applyingFilter("CIVignette", parameters: [
                kCIInputIntensityKey: amount * 2,
                kCIInputRadiusKey: 2.0,
            ])
        case .bloom:
            output = input.applyingFilter("CIBloom", parameters: [
                kCIInputRadiusKey: 20.0,
                kCIInputIntensityKey: amount,
            ])
        case .posterize:
            output = input.applyingFilter("CIColorPosterize", parameters: [
                "inputLevels": max(2, Double(effect.levels ?? 6)),
            ])
        case .scanlines, .grain:
            throw Issue.effectUnavailable
        }
        // This boundary quantizes each filter to sRGB RGBA8. A fused float graph changes pixels.
        guard let space = SceneRenderer.colorSpace,
              let result = context.createCGImage(output.cropped(to: input.extent), from: input.extent,
                                                  format: .RGBA8, colorSpace: space) else {
            throw Issue.effectUnavailable
        }
        return result
    }

    static func apply(_ effects: [SceneEffect], to image: CGImage,
                      context: CIContext = defaultContext,
                      checkpoint: () throws -> Void = {}) throws -> CGImage {
        func isOverlay(_ effect: SceneEffect) -> Bool { effect.kind == .scanlines || effect.kind == .grain }
        var index = effects.startIndex
        var frame = image
        while index < effects.endIndex {
            try checkpoint()
            let effect = effects[index]
            index += 1
            if isOverlay(effect) {
                let first = index
                while index < effects.endIndex, isOverlay(effects[index]) { index += 1 }
                frame = try overlayBitmap(frame) { bitmap in
                    // These draws touch only whole pixels and do not need antialiasing.
                    bitmap.setAllowsAntialiasing(false)
                    drawOverlay(effect, in: bitmap, width: image.width, height: image.height)
                    for overlay in effects[first..<index] {
                        try checkpoint()
                        drawOverlay(overlay, in: bitmap, width: image.width, height: image.height)
                    }
                }
            } else {
                frame = try applyFilter(effect, to: frame, context: context)
            }
        }
        return frame
    }

    private static func drawOverlay(_ effect: SceneEffect, in context: CGContext, width: Int, height: Int) {
        let amount = effect.amount ?? 0.3
        if effect.kind == .scanlines {
            context.setFillColor(CGColor(gray: 0, alpha: amount * 0.5))
            for y in stride(from: 0, to: height, by: 6) {
                context.fill(CGRect(x: 0, y: y, width: width, height: 3))
            }
        } else if !drawGrain(amount: amount, in: context, width: width, height: height) {
            let black = CGColor(gray: 0, alpha: amount * 0.12)
            let white = CGColor(gray: 1, alpha: amount * 0.12)
            var rng = LCG(state: 99)
            for _ in 0..<60_000 {
                context.setFillColor(rng.next() > 0.5 ? white : black)
                let x = Int(rng.next() * Double(width))
                let y = Int(rng.next() * Double(height))
                context.fill(CGRect(x: x, y: y, width: 2, height: 2))
            }
        }
    }

    /// Grain blends two premultiplied 8-bit fills per hit; writing the same rounded byte arithmetic straight
    /// into the sRGB RGBA8 buffer matches Quartz byte-for-byte without 60,000 context fills per frame.
    private static func drawGrain(amount: Double, in context: CGContext, width: Int, height: Int) -> Bool {
        guard let data = context.data, context.bitsPerComponent == 8, context.bitsPerPixel == 32,
              context.alphaInfo == .premultipliedLast, context.bytesPerRow >= width * 4,
              context.bitmapInfo.rawValue & CGBitmapInfo.byteOrder32Big.rawValue != 0 else { return false }
        let stride = context.bytesPerRow
        let pixels = data.bindMemory(to: UInt8.self, capacity: stride * height)
        let alpha = max(0, min(255, Int((amount * 0.12 * 255).rounded())))
        let inverse = 255 - alpha
        var rng = LCG(state: 99)
        for _ in 0..<60_000 {
            let source = rng.next() > 0.5 ? alpha : 0
            let x = Int(rng.next() * Double(width))
            let y = Int(rng.next() * Double(height))
            let x0 = max(0, x), x1 = min(width, x + 2)
            // Quartz fills in bottom-up user space; bitmap memory row 0 is the top scanline.
            let y0 = max(0, height - y - 2), y1 = min(height, height - y)
            guard x0 < x1, y0 < y1 else { continue }
            for row in y0..<y1 {
                var index = row * stride + x0 * 4
                for _ in x0..<x1 {
                    for channel in 0..<3 {
                        let blended = (Int(pixels[index + channel]) * inverse + 127) / 255
                        pixels[index + channel] = UInt8(min(255, source + blended))
                    }
                    let alphaBlended = (Int(pixels[index + 3]) * inverse + 127) / 255
                    pixels[index + 3] = UInt8(min(255, alpha + alphaBlended))
                    index += 4
                }
            }
        }
        return true
    }

    private static func overlayBitmap(_ image: CGImage, _ draw: (CGContext) throws -> Void) throws -> CGImage {
        guard let space = SceneRenderer.colorSpace else { throw Issue.graphicsUnavailable }
        if image.width == SceneRenderer.width, image.height == SceneRenderer.height {
            return try EffectBitmap.render(image, in: space, draw)
        }
        let rgba = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: rgba) else {
            throw Issue.graphicsUnavailable
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        try draw(context)
        guard let result = context.makeImage() else { throw Issue.effectUnavailable }
        return result
    }

    /// Pool only portrait RGBA surfaces. The image provider owns its surface until its last consumer
    /// releases it; never return a buffer while Core Image or the encoder can still read it.
    private final class EffectBitmap: @unchecked Sendable {
        static let stride = SceneRenderer.width * 4
        static let byteCount = stride * SceneRenderer.height
        private static let idle = Mutex<[EffectBitmap]>([])
        private let bytes: UnsafeMutableRawPointer

        private init() throws {
            var bytes: UnsafeMutableRawPointer? = nil
            guard posix_memalign(&bytes, 64, Self.byteCount) == 0, let bytes else { throw Issue.graphicsUnavailable }
            self.bytes = bytes
        }

        deinit { free(bytes) }

        static func render(_ image: CGImage, in space: CGColorSpace,
                           _ draw: (CGContext) throws -> Void) throws -> CGImage {
            let bitmap = try idle.withLock { $0.popLast() } ?? EffectBitmap()
            let width = SceneRenderer.width, height = SceneRenderer.height
            let rgba = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            do {
                guard let context = CGContext(data: bitmap.bytes, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: stride, space: space, bitmapInfo: rgba) else {
                    throw Issue.graphicsUnavailable
                }
                // Match a fresh Quartz bitmap and clear any pixels from a previous frame.
                memset(bitmap.bytes, 0, byteCount)
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                try draw(context)
            }
            let owner = Unmanaged.passRetained(bitmap)
            guard let provider = CGDataProvider(dataInfo: owner.toOpaque(), data: bitmap.bytes, size: byteCount,
                                               releaseData: { owner, _, _ in
                guard let owner else { return }
                let surface = Unmanaged<EffectBitmap>.fromOpaque(owner).takeRetainedValue()
                EffectBitmap.idle.withLock { if $0.count < 4 { $0.append(surface) } }
            }) else {
                owner.release()
                throw Issue.effectUnavailable
            }
            guard let result = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                       bytesPerRow: stride, space: space, bitmapInfo: .init(rawValue: rgba),
                                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
                throw Issue.effectUnavailable
            }
            return result
        }
    }
}
