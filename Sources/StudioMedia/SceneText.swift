import CoreGraphics
import CoreText
import Foundation
import StudioCore

/// T026 text layout for SceneV1: edition slots, explicit font list with a Vietnamese-capable fallback
/// cascade, and metric-based fitting that always keeps the complete shaped line inside the canvas.
enum SceneText {
    struct Input: Codable, Equatable, Sendable {
        let productName: LocalizedText
        let lines: [String: LocalizedText]
        let facts: [String: LocalizedText]

        init(productName: LocalizedText, lines: [String: LocalizedText] = [:],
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

    struct Layout {
        let line: CTLine
        let inkBounds: CGRect
        let origin: CGPoint
        let fontSize: CGFloat
    }

    /// Explicit font list; the first available face is primary and the rest form the glyph cascade.
    static let regularFonts = ["HelveticaNeue", "ArialUnicodeMS", "Helvetica"]
    static let boldFonts = ["HelveticaNeue-Bold", "HelveticaNeue", "ArialUnicodeMS"]

    static func font(size: CGFloat, weight: SceneTextWeight) -> CTFont {
        let names = weight == .bold ? boldFonts : regularFonts
        var primary: CTFont?
        var primaryName = names[0]
        for name in names {
            let candidate = CTFontCreateWithName(name as CFString, size, nil)
            guard (CTFontCopyPostScriptName(candidate) as String) == name else { continue }
            primary = candidate
            primaryName = name
            break
        }
        let base = primary ?? CTFontCreateWithName(names[0] as CFString, size, nil)
        let cascade = names.filter { $0 != primaryName }.map {
            CTFontDescriptorCreateWithNameAndSize($0 as CFString, size) as CTFontDescriptor
        }
        guard !cascade.isEmpty else { return base }
        let attributes = [kCTFontCascadeListAttribute: cascade] as CFDictionary
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base), attributes)
        return CTFontCreateWithFontDescriptor(descriptor, size, nil)
    }

    /// Shaped line and ink bounds at the requested size, without fitting or truncation.
    static func intrinsic(_ text: String, for node: SceneNode, canvas: CGRect,
                          color: CGColor? = nil) throws -> Layout {
        guard let fraction = node.size, fraction.isFinite, fraction > 0 else {
            throw SceneDecodeError(reason: .badNumber, path: "text.size")
        }
        guard canvas.width > 0, canvas.height > 0 else {
            throw SceneDecodeError(reason: .outOfRange, path: "canvas")
        }
        let size = max(1, CGFloat(fraction) * canvas.width)
        let line = makeLine(text, size: size, weight: node.weight ?? .regular, color: color)
        let advance = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let bounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
        let anchorX = CGFloat(node.x ?? 0.5) * canvas.width
        let baselineY = CGFloat(node.y ?? 0.5) * canvas.height
        let origin = originX(advance: advance, anchorX: anchorX, align: node.align ?? .center)
        return Layout(line: line, inkBounds: inkBounds(bounds, originX: origin, baselineY: baselineY),
                      origin: CGPoint(x: origin, y: baselineY), fontSize: size)
    }

    static func layout(_ text: String, for node: SceneNode, canvas: CGRect,
                       color: CGColor? = nil) throws -> Layout {
        guard let fraction = node.size, fraction.isFinite, fraction > 0 else {
            throw SceneDecodeError(reason: .badNumber, path: "text.size")
        }
        guard canvas.width > 0, canvas.height > 0 else {
            throw SceneDecodeError(reason: .outOfRange, path: "canvas")
        }
        let weight = node.weight ?? .regular
        let align = node.align ?? .center
        let anchorX = CGFloat(node.x ?? 0.5) * canvas.width
        let baselineY = CGFloat(node.y ?? 0.5) * canvas.height
        let requested = max(1, CGFloat(fraction) * canvas.width)
        let available: CGFloat = switch align {
        case .left: canvas.maxX - anchorX
        case .right: anchorX - canvas.minX
        case .center: 2 * min(anchorX - canvas.minX, canvas.maxX - anchorX)
        }
        let widthBudget = max(1, available)

        var size = requested
        for _ in 0..<10 {
            let line = makeLine(text, size: size, weight: weight, color: color)
            let advance = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            let bounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
            let origin = originX(advance: advance, anchorX: anchorX, align: align)
            let ink = inkBounds(bounds, originX: origin, baselineY: baselineY)

            // Fit the full shaped line (never truncate) to its horizontal budget and the canvas.
            var scale: CGFloat = 1
            let inkWidth = max(advance, bounds.maxX - min(0, bounds.minX))
            if inkWidth > widthBudget { scale = min(scale, widthBudget / max(1, inkWidth)) }
            if bounds.maxY > baselineY - canvas.minY {
                scale = min(scale, (baselineY - canvas.minY) / max(1, bounds.maxY))
            }
            let descender = max(0, -bounds.minY)
            if descender > canvas.maxY - baselineY {
                scale = min(scale, (canvas.maxY - baselineY) / max(1, descender))
            }
            if ink.width > 0, ink.height > 0, !canvas.contains(ink) {
                let horizontal = min(
                    ink.minX < canvas.minX ? (anchorX - canvas.minX) / max(1, anchorX - ink.minX) : 1,
                    ink.maxX > canvas.maxX ? (canvas.maxX - anchorX) / max(1, ink.maxX - anchorX) : 1)
                let vertical = min(
                    ink.minY < canvas.minY ? (baselineY - canvas.minY) / max(1, baselineY - ink.minY) : 1,
                    ink.maxY > canvas.maxY ? (canvas.maxY - baselineY) / max(1, ink.maxY - baselineY) : 1)
                scale = min(scale, min(horizontal, vertical))
            }
            if scale >= 0.999 {
                return Layout(line: line, inkBounds: ink, origin: CGPoint(x: origin, y: baselineY), fontSize: size)
            }
            size *= max(0.05, scale * 0.997)
        }
        let line = makeLine(text, size: size, weight: weight, color: color)
        let advance = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let bounds = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
        let origin = originX(advance: advance, anchorX: anchorX, align: align)
        return Layout(line: line, inkBounds: inkBounds(bounds, originX: origin, baselineY: baselineY),
                      origin: CGPoint(x: origin, y: baselineY), fontSize: size)
    }

    private static func makeLine(_ text: String, size: CGFloat, weight: SceneTextWeight,
                                 color: CGColor?) -> CTLine {
        let font = font(size: size, weight: weight)
        var attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
        ]
        if let color {
            attributes[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = color
        }
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }

    private static func originX(advance: CGFloat, anchorX: CGFloat, align: SceneTextAlign) -> CGFloat {
        switch align {
        case .left: anchorX
        case .center: anchorX - advance / 2
        case .right: anchorX - advance
        }
    }

    private static func inkBounds(_ lineBounds: CGRect, originX: CGFloat, baselineY: CGFloat) -> CGRect {
        CGRect(x: originX + lineBounds.minX, y: baselineY - lineBounds.maxY,
               width: lineBounds.width, height: lineBounds.height)
    }
}
