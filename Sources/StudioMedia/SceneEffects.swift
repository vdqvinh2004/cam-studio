import CoreGraphics
import CoreImage
import Foundation
import StudioCore

/// T027 pixel grids, seeded particles and the R-06 effect path: default Core Image GPU context,
/// with scanlines and grain drawn deterministically into an sRGB bitmap.
enum SceneEffects {
    static let defaultContext = CIContext()

    private static let paintLock = NSLock()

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

    static func apply(_ effect: SceneEffect, to image: CGImage,
                      context: CIContext = defaultContext) throws -> CGImage {
        let amount = effect.amount ?? 0.3
        switch effect.kind {
        case .scanlines:
            return try scanlines(image, amount: amount)
        case .grain:
            return try grain(image, amount: amount)
        case .vignette, .bloom, .posterize:
            let input = CIImage(cgImage: image)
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
                fatalError("handled above")
            }
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let result = context.createCGImage(output.cropped(to: input.extent), from: input.extent,
                                                      format: .RGBA8, colorSpace: space) else {
                throw Issue.effectUnavailable
            }
            return result
        }
    }

    static func apply(_ effects: [SceneEffect], to image: CGImage,
                      context: CIContext = defaultContext,
                      checkpoint: () throws -> Void = {}) throws -> CGImage {
        var frame = image
        for effect in effects {
            try checkpoint()
            frame = try apply(effect, to: frame, context: context)
        }
        return frame
    }

    private static func scanlines(_ image: CGImage, amount: Double) throws -> CGImage {
        try paintLock.withLock {
            let context = try bitmap(width: image.width, height: image.height)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            context.setFillColor(CGColor(gray: 0, alpha: amount * 0.5))
            var y = 0
            while y < image.height {
                context.fill(CGRect(x: 0, y: y, width: image.width, height: 3))
                y += 6
            }
            guard let result = context.makeImage() else { throw Issue.effectUnavailable }
            return result
        }
    }

    private static func grain(_ image: CGImage, amount: Double) throws -> CGImage {
        try paintLock.withLock {
            let context = try bitmap(width: image.width, height: image.height)
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let dark = CGColor(gray: 0, alpha: amount * 0.12)
            let light = CGColor(gray: 1, alpha: amount * 0.12)
            var rng = LCG(state: 99)
            for _ in 0..<60_000 {
                context.setFillColor(rng.next() > 0.5 ? light : dark)
                let x = Int(rng.next() * Double(image.width))
                let y = Int(rng.next() * Double(image.height))
                context.fill(CGRect(x: x, y: y, width: 2, height: 2))
            }
            guard let result = context.makeImage() else { throw Issue.effectUnavailable }
            return result
        }
    }

    private static func bitmap(width: Int, height: Int) throws -> CGContext {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw Issue.graphicsUnavailable }
        let rgba = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: rgba) else {
            throw Issue.graphicsUnavailable
        }
        return context
    }
}
