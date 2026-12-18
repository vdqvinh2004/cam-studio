import Foundation

/// Pure pre-draw cost estimate calibrated against the R-03 reference and stress measurements.
/// Milliseconds are estimates for the reference Mac; the frame gate applies the 1.5x safety factor.
public struct SceneCost: Equatable, Sendable {
    public struct NodeCost: Equatable, Sendable {
        public let nodeID: String
        public let milliseconds: Double

        public init(nodeID: String, milliseconds: Double) {
            self.nodeID = nodeID
            self.milliseconds = milliseconds
        }
    }

    public static let baseMilliseconds = 50.0
    /// Worst-case decode of one admitted photo; measured PNG decode was 160-238 ms in R-03 calibration.
    public static let imageDecodeMilliseconds = 200.0
    public static let frameSafetyFactor = 1.5
    public static let nodeBudgetMilliseconds = SceneLimits.maxNodeCostMs
    public static let frameBudgetMilliseconds = SceneLimits.maxFrameCostMs

    public let nodes: [NodeCost]
    public let effectsMilliseconds: Double
    public let frameMilliseconds: Double

    public var nodeMilliseconds: Double { nodes.reduce(0) { $0 + $1.milliseconds } }
    public var frameMillisecondsWithSafetyFactor: Double { frameMilliseconds * Self.frameSafetyFactor }
    public var maximumNodeMilliseconds: Double { nodes.map(\.milliseconds).max() ?? 0 }
    public var overBudgetNodeIDs: [String] {
        nodes.filter { $0.milliseconds > Self.nodeBudgetMilliseconds }.map(\.nodeID)
    }
    public var isNodeOverBudget: Bool { maximumNodeMilliseconds > Self.nodeBudgetMilliseconds }
    public var isFrameOverBudget: Bool { frameMillisecondsWithSafetyFactor > Self.frameBudgetMilliseconds }
    public var isOverBudget: Bool { isNodeOverBudget || isFrameOverBudget }
    public var withinBudget: Bool { !isOverBudget }

    public static func estimate(_ scene: SceneV1) -> SceneCost {
        let zoom = maximumCameraZoom(scene)
        var decodedImages = Set<String>()
        let nodeCosts = scene.nodes.map { node in
            var milliseconds = nodeCost(node, zoom: zoom)
            // The renderer prepares one bounded decode per distinct image asset; price that work
            // on the first node that needs it, independently of the tiny painted box.
            if node.kind == .image, let digest = node.assetDigest, decodedImages.insert(digest).inserted {
                milliseconds += imageDecodeMilliseconds
            }
            return NodeCost(nodeID: node.id, milliseconds: milliseconds)
        }
        let effects = scene.effects.reduce(0) { $0 + effectCost($1) }
        let frame = baseMilliseconds + nodeCosts.reduce(0) { $0 + $1.milliseconds } + effects
        return SceneCost(nodes: nodeCosts, effectsMilliseconds: effects, frameMilliseconds: frame)
    }

    public static func isOverBudget(_ scene: SceneV1) -> Bool {
        estimate(scene).isOverBudget
    }

    public static func nodeCost(_ node: SceneNode) -> Double {
        nodeCost(node, zoom: 1)
    }

    private static func nodeCost(_ node: SceneNode, zoom: Double) -> Double {
        switch node.kind {
        case .rect, .image:
            return 16 * coveredArea(node, zoom: zoom)
        case .gradient, .ellipse:
            return 20 * coveredArea(node, zoom: zoom)
        case .poly:
            return 16 * coveredArea(node, zoom: zoom) + 0.4 * Double(node.pts?.count ?? 0)
        case .path:
            let commands = Double(node.d?.count ?? 0)
            // Fixed full-canvas charges badly overpriced short outlines. Keep the quadratic
            // stroking term for dense, self-crossing paths even when their footprint is small.
            return 16 * coveredArea(node, zoom: zoom) + (node.stroke == nil
                ? 0.3 * commands
                : 0.7 * commands + 0.024 * commands * commands)
        case .text:
            return 0.7
        case .pixelGrid:
            let rows = node.rows ?? []
            let width = rows.map(\.count).max() ?? 0
            return 0.0015 * Double(width * rows.count)
        case .particles:
            let count = Double(max(0, node.count ?? 0))
            let size = max(0, node.size ?? 0)
            let animatedSize = animatedMaximum(node, "size") ?? size
            let transform = max(1, animatedMaximum(node, "scale") ?? 1) * zoom
            let scale = max(size, animatedSize) * transform / 0.1
            return count * 0.20 * scale * scale
        case .character:
            // R-03 did not measure a character node; charge its covered box at the solid-shape rate until measured.
            return 16 * coveredArea(node, zoom: zoom)
        }
    }

    public static func effectCost(_ effect: SceneEffect) -> Double {
        switch effect.kind {
        case .vignette: 42
        case .grain: 55
        case .scanlines: 12
        case .bloom: 50
        case .posterize: 25
        }
    }

    private static func maximumCameraZoom(_ scene: SceneV1) -> Double {
        guard !scene.camera.isEmpty else { return 1 }
        let scales = scene.camera.map(\.scale).filter(\.isFinite).map(abs)
        return max(1, scales.max() ?? 1)
    }

    /// Largest magnitude of a numeric keyframe track; eases are monotone so this bounds every frame.
    private static func animatedMaximum(_ node: SceneNode, _ property: String) -> Double? {
        var result: Double?
        for track in node.anim where track.prop == property {
            for key in track.keys {
                guard case let .number(value) = key.value, value.isFinite else { continue }
                let magnitude = abs(value)
                result = result.map { max($0, magnitude) } ?? magnitude
            }
        }
        return result
    }

    private static func coveredArea(_ node: SceneNode, zoom: Double) -> Double {
        switch node.kind {
        case .rect, .gradient, .ellipse, .image, .character:
            let baseWidth: Double
            let baseHeight: Double
            switch node.kind {
            case .ellipse:
                baseWidth = 2 * max(0, node.rx ?? 0)
                baseHeight = 2 * max(0, node.ry ?? 0)
            case .character:
                baseWidth = max(0, node.size ?? 0)
                baseHeight = max(0, node.size ?? 0)
            default:
                baseWidth = max(0, node.w ?? 0)
                baseHeight = max(0, node.h ?? 0)
            }
            var width = max(baseWidth, animatedMaximum(node, "w") ?? 0)
            var height = max(baseHeight, animatedMaximum(node, "h") ?? 0)
            var sizeScale = 1.0
            if node.kind == .ellipse {
                width = max(width, 2 * (animatedMaximum(node, "rx") ?? 0))
                height = max(height, 2 * (animatedMaximum(node, "ry") ?? 0))
            }
            if let size = animatedMaximum(node, "size") {
                sizeScale = max(sizeScale, size)
                if node.kind == .ellipse {
                    width = max(width, 2 * size)
                    height = max(height, 2 * size)
                } else {
                    width = max(width, width * size, size)
                    height = max(height, height * size, size)
                }
            }
            let transform = max(1, animatedMaximum(node, "scale") ?? 1) * zoom
            let stroke = max(0, node.strokeW ?? 0) * sizeScale
            let transformedWidth = (width + stroke) * transform
            let transformedHeight = (height + stroke) * transform
            // A rotated box's peak AABB is bounded by the square of its diagonal.
            let rotation = animatedMaximum(node, "rotation") ?? 0
            let area = rotation > 0
                ? transformedWidth * transformedWidth + transformedHeight * transformedHeight
                : transformedWidth * transformedHeight
            return min(1, max(0, area))
        case .poly:
            let pts = node.pts ?? []
            guard pts.count > 2 else { return 0 }
            // Sum absolute fan triangles so opposite winding cannot cancel visible coverage.
            let anchor = pts[0]
            var filledArea = 0.0
            var perimeter = 0.0
            var minX = Double.infinity, maxX = -Double.infinity
            var minY = Double.infinity, maxY = -Double.infinity
            for index in pts.indices {
                let first = pts[index]
                let second = pts[(index + 1) % pts.count]
                let dx = second.x - first.x, dy = second.y - first.y
                perimeter += (dx * dx + dy * dy).squareRoot()
                minX = min(minX, first.x); maxX = max(maxX, first.x)
                minY = min(minY, first.y); maxY = max(maxY, first.y)
            }
            for index in 1..<(pts.count - 1) {
                let a = pts[index], b = pts[index + 1]
                let cross = (a.x - anchor.x) * (b.y - anchor.y) - (b.x - anchor.x) * (a.y - anchor.y)
                filledArea += abs(cross) / 2
            }
            let stroke = max(0, node.strokeW ?? 0)
            var coverage = filledArea + perimeter * stroke / 2 + .pi * stroke * stroke / 4
            var transform = max(1, animatedMaximum(node, "scale") ?? 1)
            if let size = animatedMaximum(node, "size") {
                transform = max(transform, size)
                let extent = max(maxX - minX, maxY - minY)
                if extent > 0 { transform = max(transform, size / extent) }
            }
            let boxWidth = maxX - minX, boxHeight = maxY - minY
            if let width = animatedMaximum(node, "w"), boxWidth > 0 {
                transform = max(transform, width / boxWidth)
            }
            if let height = animatedMaximum(node, "h"), boxHeight > 0 {
                transform = max(transform, height / boxHeight)
            }
            if (animatedMaximum(node, "rotation") ?? 0) > 0 {
                let w = boxWidth + stroke, h = boxHeight + stroke
                coverage = max(coverage, w * w + h * h)
            }
            let scaled = coverage * transform * transform * zoom * zoom
            return min(1, max(0, scaled))
        case .path:
            // Béziers stay inside their control-point envelope; viewport clipping cannot add area.
            var minX = Double.infinity, maxX = -Double.infinity
            var minY = Double.infinity, maxY = -Double.infinity
            func include(_ p: ScenePoint) {
                minX = min(minX, p.x); maxX = max(maxX, p.x)
                minY = min(minY, p.y); maxY = max(maxY, p.y)
            }
            for command in node.d ?? [] {
                switch command {
                case let .move(p), let .line(p): include(p)
                case let .quad(c, p): include(c); include(p)
                case let .curve(a, b, p): include(a); include(b); include(p)
                case .close: break
                }
            }
            guard minX.isFinite, minY.isFinite else { return 1 }
            // Retain the full-canvas bound while path dimension/size tracks lack raster semantics.
            if node.anim.contains(where: { ["w", "h", "size", "rotation"].contains($0.prop) }) { return 1 }
            let stroke = node.stroke == nil ? 0 : max(0, node.strokeW ?? 0.004)
            let scale = max(1, animatedMaximum(node, "scale") ?? 1) * zoom
            return min(1, (maxX - minX + stroke) * (maxY - minY + stroke) * scale * scale)
        case .text, .pixelGrid, .particles:
            return 0
        }
    }
}
