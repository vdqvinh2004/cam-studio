import Foundation
import StudioCore

/// Deterministic shot-relative motion evaluation for SceneV1 (FR-008, R-06/R-07).
/// No wall-clock, randomness or mutable state: the same scene and time always give the same values.
public enum SceneMotion {
    public struct Camera: Equatable, Sendable {
        public let scale: Double
        public let x: Double
        public let y: Double

        public init(scale: Double = 1, x: Double = 0, y: Double = 0) {
            self.scale = scale
            self.x = x
            self.y = y
        }
    }

    /// Progress 0...1 for one segment; conventional symmetric quadratic curves.
    public static func ease(_ ease: SceneEase, _ progress: Double) -> Double {
        let p = min(max(progress, 0), 1)
        switch ease {
        case .linear:
            return p
        case .easeIn:
            return p * p
        case .out:
            return 1 - (1 - p) * (1 - p)
        case .inOut:
            if p < 0.5 { return 2 * p * p }
            let q = -2 * p + 2
            return 1 - q * q / 2
        }
    }

    /// Interpolated value of one animation track at shot-relative time. Clamps outside its key range.
    /// Colour values may use hex or palette refs resolved against `palette`.
    public static func value(for track: SceneAnimationTrack, at time: Double,
                             palette: [String] = []) -> SceneAnimationValue? {
        guard let first = track.keys.first, let last = track.keys.last else { return nil }
        if time <= first.t { return first.value }
        if time >= last.t { return last.value }
        for index in 0..<(track.keys.count - 1) {
            let a = track.keys[index]
            let b = track.keys[index + 1]
            guard time >= a.t, time <= b.t else { continue }
            if time == a.t { return a.value }
            if time == b.t { return b.value }
            guard b.t > a.t else { return b.value }
            let progress = (time - a.t) / (b.t - a.t)
            return interpolate(a.value, b.value, progress: ease(track.ease, progress), palette: palette)
        }
        return last.value
    }

    /// Current value of every animated property on a node at shot-relative time.
    public static func values(for node: SceneNode, at time: Double,
                              palette: [String] = []) -> [String: SceneAnimationValue] {
        var result: [String: SceneAnimationValue] = [:]
        for track in node.anim {
            if let current = value(for: track, at: time, palette: palette) {
                result[track.prop] = current
            }
        }
        return result
    }

    /// Resolves the animated node geometry and colour tracks once so the export renderer and pane
    /// preview agree on fallbacks such as `size` driving `w`/`h`, ellipse radii and grid width.
    public static func resolved(_ node: SceneNode, values: [String: SceneAnimationValue]) -> SceneNode {
        if values.isEmpty { return node }
        func number(_ prop: String) -> Double? {
            if case let .number(value)? = values[prop], value.isFinite { return value }
            return nil
        }
        func override(_ prop: String, _ fallback: Double?) -> Double? {
            number(prop) ?? fallback
        }
        let x = override("x", node.x)
        let y = override("y", node.y)
        var w = override("w", node.w)
        var h = override("h", node.h)
        let cx = override("cx", node.cx)
        let cy = override("cy", node.cy)
        var rx = override("rx", node.rx)
        var ry = override("ry", node.ry)
        let size = override("size", node.size)
        if let sizeValue = number("size") {
            switch node.kind {
            case .rect, .gradient, .image:
                if number("w") == nil { w = sizeValue }
                if number("h") == nil { h = sizeValue }
            case .ellipse:
                if number("rx") == nil { rx = sizeValue }
                if number("ry") == nil { ry = sizeValue }
            case .pixelGrid:
                if number("w") == nil { w = sizeValue }
            case .text, .particles, .character, .poly, .path:
                break
            }
        }
        var fill = node.fill
        if case let .color(hex)? = values["fill"] { fill = hex }
        return SceneNode(id: node.id, kind: node.kind, depth: node.depth, anim: node.anim,
                         x: x, y: y, w: w, h: h, cx: cx, cy: cy, rx: rx, ry: ry,
                         radius: node.radius, strokeW: node.strokeW, pts: node.pts, d: node.d,
                         slot: node.slot, size: size, color: node.color, align: node.align,
                         weight: node.weight, rows: node.rows, colors: node.colors,
                         preset: node.preset, seed: node.seed, count: node.count,
                         fill: fill, stroke: node.stroke, top: node.top, bottom: node.bottom,
                         assetDigest: node.assetDigest, fit: node.fit, ref: node.ref,
                         pose: node.pose, expression: node.expression)
    }

    /// Camera state at shot-relative time; `depth` (Node.depth, 0...1) scales the camera shift only.
    public static func camera(in scene: SceneV1, at time: Double, depth: Double = 1) -> Camera {
        let parallax = min(max(depth, 0), 1)
        let keys = scene.camera
        guard let first = keys.first, let last = keys.last else {
            return Camera()
        }
        let raw: (scale: Double, x: Double, y: Double)
        if time <= first.t {
            raw = (first.scale, first.x, first.y)
        } else if time >= last.t {
            raw = (last.scale, last.x, last.y)
        } else {
            var found = false
            var interpolated: (Double, Double, Double) = (1, 0, 0)
            for index in 0..<(keys.count - 1) {
                let a = keys[index]
                let b = keys[index + 1]
                guard time >= a.t, time <= b.t else { continue }
                if time == a.t {
                    interpolated = (a.scale, a.x, a.y)
                } else if time == b.t {
                    interpolated = (b.scale, b.x, b.y)
                } else if b.t > a.t {
                    let progress = ease(a.ease, (time - a.t) / (b.t - a.t))
                    interpolated = (a.scale + (b.scale - a.scale) * progress,
                                    a.x + (b.x - a.x) * progress,
                                    a.y + (b.y - a.y) * progress)
                } else {
                    interpolated = (b.scale, b.x, b.y)
                }
                found = true
                break
            }
            raw = found ? interpolated : (last.scale, last.x, last.y)
        }
        return Camera(scale: raw.scale, x: raw.x * parallax, y: raw.y * parallax)
    }

    private static func interpolate(_ start: SceneAnimationValue, _ end: SceneAnimationValue,
                                    progress: Double, palette: [String]) -> SceneAnimationValue {
        switch (start, end) {
        case let (.number(a), .number(b)):
            return .number(a + (b - a) * progress)
        case let (.color(a), .color(b)):
            if let from = rgba(a, palette: palette), let to = rgba(b, palette: palette) {
                let channels = zip(from, to).map { $0 + ($1 - $0) * progress }
                let rounded = channels.map { Int($0.rounded()) }
                return .color(String(format: "#%02X%02X%02X%02X",
                                     rounded[0], rounded[1], rounded[2], rounded[3]))
            }
            return progress < 0.5 ? start : end
        default:
            return progress < 0.5 ? start : end
        }
    }

    /// Resolves palette refs and parses `#RRGGBB`/`#RRGGBBAA` into RGBA 0...255 channels.
    private static func rgba(_ text: String, palette: [String]) -> [Double]? {
        let hexText: String
        if text.hasPrefix("p") {
            guard let index = Int(text.dropFirst()), palette.indices.contains(index) else { return nil }
            hexText = palette[index]
        } else {
            hexText = text
        }
        guard hexText.hasPrefix("#") else { return nil }
        let hex = Array(hexText.dropFirst())
        guard hex.count == 6 || hex.count == 8 else { return nil }
        var values: [Double] = []
        values.reserveCapacity(4)
        var index = 0
        while index < hex.count {
            guard let value = UInt8(String(hex[index...index + 1]), radix: 16) else { return nil }
            values.append(Double(value))
            index += 2
        }
        if values.count == 3 { values.append(255) }
        return values
    }
}
