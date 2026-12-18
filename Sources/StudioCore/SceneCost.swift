import Foundation

/// Pure pre-draw cost estimate and budget from the first-fit model in R-03 section 4.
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

    public static let baseMilliseconds = 130.0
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
        let nodeCosts = scene.nodes.map { NodeCost(nodeID: $0.id, milliseconds: nodeCost($0)) }
        let effects = scene.effects.reduce(0) { $0 + effectCost($1) }
        let frame = baseMilliseconds + nodeCosts.reduce(0) { $0 + $1.milliseconds } + effects
        return SceneCost(nodes: nodeCosts, effectsMilliseconds: effects, frameMilliseconds: frame)
    }

    public static func isOverBudget(_ scene: SceneV1) -> Bool {
        estimate(scene).isOverBudget
    }

    public static func nodeCost(_ node: SceneNode) -> Double {
        switch node.kind {
        case .rect, .gradient, .ellipse, .image:
            return 12 * coveredArea(node)
        case .poly:
            return 12 * coveredArea(node) + 0.4 * Double(node.pts?.count ?? 0)
        case .path:
            let commands = Double(node.d?.count ?? 0)
            return 12 * coveredArea(node) + (node.stroke == nil
                ? 0.22 * commands
                : 15 + 0.02 * commands * commands)
        case .text:
            return 0.5
        case .pixelGrid:
            let rows = node.rows ?? []
            let width = rows.map(\.count).max() ?? 0
            return 0.0015 * Double(width * rows.count)
        case .particles:
            let count = Double(max(0, node.count ?? 0))
            let scale = max(0, node.size ?? 0) / 0.1
            return count * 0.20 * scale * scale
        case .character:
            // R-03 did not measure a character node; charge its covered box at the solid-shape rate until measured.
            return 12 * coveredArea(node)
        }
    }

    public static func effectCost(_ effect: SceneEffect) -> Double {
        switch effect.kind {
        case .vignette: 20
        case .grain: 110
        case .scanlines: 12
        case .bloom: 100
        case .posterize: 25
        }
    }

    private static func coveredArea(_ node: SceneNode) -> Double {
        switch node.kind {
        case .rect, .gradient, .image:
            return min(1, max(0, node.w ?? 0) * max(0, node.h ?? 0))
        case .ellipse:
            return min(1, 4 * max(0, node.rx ?? 0) * max(0, node.ry ?? 0))
        case .poly:
            let pts = node.pts ?? []
            guard pts.count > 2 else { return 0 }
            var sum = 0.0
            for index in pts.indices {
                let first = pts[index]
                let second = pts[(index + 1) % pts.count]
                sum += first.x * second.y - second.x * first.y
            }
            return min(1, abs(sum) / 2)
        case .path:
            return 1
        case .character:
            let size = max(0, node.size ?? 0)
            return min(1, size * size)
        case .text, .pixelGrid, .particles:
            return 0
        }
    }
}
