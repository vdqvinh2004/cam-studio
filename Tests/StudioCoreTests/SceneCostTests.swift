import Foundation
import StudioCore
import Testing

private enum CostFixtures {
    static func point(_ index: Int, count: Int, radius: Double = 0.4) -> ScenePoint {
        let angle = 2 * Double.pi * Double(index) / Double(count)
        return ScenePoint(x: 0.5 + radius * cos(angle), y: 0.5 + radius * sin(angle))
    }

    static func polygon(id: String, points: Int) -> SceneNode {
        SceneNode(id: id, kind: .poly, pts: (0..<points).map { point($0, count: points) }, fill: "#000000")
    }

    static func gradient(id: String) -> SceneNode {
        SceneNode(id: id, kind: .gradient, x: 0, y: 0, w: 1, h: 1, top: "#000000", bottom: "#FFFFFF")
    }

    static func strokedPath(id: String, commands: Int) -> SceneNode {
        var d: [ScenePathCommand] = [.move(ScenePoint(x: 0.1, y: 0.1))]
        for index in 1..<commands {
            d.append(.line(ScenePoint(x: 0.1 + 0.8 * Double(index) / Double(commands), y: 0.5)))
        }
        return SceneNode(id: id, kind: .path, strokeW: 0.02, d: d, stroke: "#FFFFFF")
    }

    static func rect(id: String) -> SceneNode {
        SceneNode(id: id, kind: .rect, x: 0, y: 1, w: 1, h: 1, fill: "#000000")
    }
}

@Test func firstFitCostModelMatchesR03Constants() throws {
    #expect(SceneCost.baseMilliseconds == 130)
    #expect(SceneCost.frameSafetyFactor == 1.5)
    #expect(SceneCost.nodeBudgetMilliseconds == 250)
    #expect(SceneCost.frameBudgetMilliseconds == 400)
    #expect(SceneLimits.maxPathCommands == 64)
    #expect(SceneLimits.maxParticleSize == 0.08)

    #expect(abs(SceneCost.nodeCost(SceneNode(id: "r", kind: .rect, x: 0, y: 0, w: 1, h: 1)) - 12) < 1e-9)
    #expect(abs(SceneCost.nodeCost(SceneNode(id: "e", kind: .ellipse, cx: 0.5, cy: 0.5, rx: 0.5, ry: 0.5)) - 12) < 1e-9)
    #expect(abs(SceneCost.nodeCost(SceneNode(id: "g", kind: .gradient, x: 0, y: 0, w: 0.5, h: 0.5)) - 3) < 1e-9)
    let triangle: [ScenePoint] = [.init(x: 0, y: 0), .init(x: 1, y: 0), .init(x: 0, y: 1)]
    #expect(abs(SceneCost.nodeCost(SceneNode(id: "p", kind: .poly, pts: triangle)) - 7.2) < 1e-9)
    #expect(abs(SceneCost.nodeCost(CostFixtures.strokedPath(id: "s", commands: 64)) - 108.92) < 1e-9)
    let fillOnly = SceneNode(id: "f", kind: .path, d: CostFixtures.strokedPath(id: "f", commands: 64).d)
    #expect(abs(SceneCost.nodeCost(fillOnly) - 26.08) < 1e-9)
    let grid = SceneNode(id: "grid", kind: .pixelGrid, x: 0, y: 0, w: 1,
                         rows: Array(repeating: String(repeating: "x", count: 128), count: 128), colors: ["x": "#000000"])
    #expect(abs(SceneCost.nodeCost(grid) - 24.576) < 1e-9)
    let dust = SceneNode(id: "dust", kind: .particles, x: 0, y: 0, w: 1, h: 1, size: 0.05, count: 2_000)
    #expect(abs(SceneCost.nodeCost(dust) - 100) < 1e-9)
    #expect(abs(SceneCost.nodeCost(SceneNode(id: "t", kind: .text, x: 0, y: 0, slot: .productName, size: 0.1)) - 0.5) < 1e-9)
    #expect(SceneCost.nodeCost(SceneNode(id: "c", kind: .character, x: 0, y: 0, size: 0.5, ref: "mika",
                                         pose: "idle", expression: "happy")) > 0)

    let expectedEffects: [(SceneEffect.Kind, Double)] = [
        (.bloom, 100), (.grain, 110), (.posterize, 25), (.vignette, 20), (.scanlines, 12),
    ]
    for (kind, expected) in expectedEffects {
        #expect(abs(SceneCost.effectCost(SceneEffect(kind: kind)) - expected) < 1e-9)
    }

    let scene = SceneV1(style: .motion, nodes: [CostFixtures.rect(id: "r")],
                        effects: [SceneEffect(kind: .vignette), SceneEffect(kind: .bloom)])
    let estimate = SceneCost.estimate(scene)
    #expect(abs(estimate.frameMilliseconds - (130 + 12 + 20 + 100)) < 1e-9)
    #expect(estimate.nodes == [.init(nodeID: "r", milliseconds: 12)])
    #expect(!estimate.isOverBudget)
}

@Test func tightenedCapsLeave64CommandPathLegalAndRefuseOverBudgetScenes() throws {
    let legal = SceneV1(style: .motion, nodes: [CostFixtures.strokedPath(id: "path64", commands: 64)])
    let legalEstimate = SceneCost.estimate(legal)
    #expect(legalEstimate.maximumNodeMilliseconds <= 250)
    #expect(legalEstimate.frameMilliseconds * 1.5 <= 400)
    #expect(!legalEstimate.isNodeOverBudget)
    #expect(!legalEstimate.isFrameOverBudget)
    #expect(!legalEstimate.isOverBudget)

    let heavyParticles = SceneV1(style: .pixel, nodes: [
        SceneNode(id: "dust", kind: .particles, x: 0, y: 0, w: 1, h: 1, size: 0.08, count: 2_000),
    ])
    let particlesEstimate = SceneCost.estimate(heavyParticles)
    #expect(particlesEstimate.isNodeOverBudget)
    #expect(particlesEstimate.overBudgetNodeIDs == ["dust"])
    #expect(particlesEstimate.isOverBudget)

    let manyShapes = SceneV1(style: .flat, nodes: (0..<20).map { CostFixtures.rect(id: "r\($0)") })
    let shapesEstimate = SceneCost.estimate(manyShapes)
    #expect(!shapesEstimate.isNodeOverBudget)
    #expect(shapesEstimate.isFrameOverBudget)
    #expect(shapesEstimate.isOverBudget)

    let d = SceneV1(style: .motion, nodes: (0..<400).map { CostFixtures.polygon(id: "p\($0)", points: 20) })
    let f = SceneV1(style: .motion, nodes: [
        SceneNode(id: "dust", kind: .particles, x: 0, y: 0, w: 1, h: 1, size: 0.08, count: 2_000),
    ])
    let h = SceneV1(style: .motion, nodes: (0..<400).map { CostFixtures.gradient(id: "g\($0)") })
    let lNodes = (0..<200).map { CostFixtures.gradient(id: "g\($0)") }
        + (0..<100).map { CostFixtures.strokedPath(id: "p\($0)", commands: 32) }
        + (0..<100).map { CostFixtures.polygon(id: "q\($0)", points: 20) }
    let lEffects = [SceneEffect.Kind.vignette, .grain, .scanlines, .bloom, .posterize].map { SceneEffect(kind: $0, amount: 0.3) }
    let l = SceneV1(style: .motion, nodes: lNodes, effects: lEffects)
    for (name, scene) in [("D", d), ("F", f), ("H", h), ("L", l)] {
        #expect(SceneCost.estimate(scene).isOverBudget, "\(name) must cross the cost gate")
    }
}

@Test func costModelAtSafetyFactorCoversMeasuredSweepNodes() throws {
    // R-03-worst-node.md section 2, measured worst node milliseconds on the reference Mac.
    let cases: [(SceneNode, Double)] = [
        (SceneNode(id: "r", kind: .rect, x: 0, y: 0, w: 1, h: 1), 7),
        (SceneNode(id: "e", kind: .ellipse, cx: 0.5, cy: 0.5, rx: 0.5, ry: 0.5), 11),
        (SceneNode(id: "g", kind: .gradient, x: 0, y: 0, w: 1, h: 1), 17),
        (CostFixtures.polygon(id: "p", points: 256), 105),
        (CostFixtures.strokedPath(id: "p16", commands: 16), 25),
        (CostFixtures.strokedPath(id: "p32", commands: 32), 28),
        (CostFixtures.strokedPath(id: "p64", commands: 64), 50),
        (CostFixtures.strokedPath(id: "p128", commands: 128), 472),
        (CostFixtures.strokedPath(id: "p256", commands: 256), 1_420),
        (SceneNode(id: "s5", kind: .particles, x: 0, y: 0, w: 1, h: 1, size: 0.05, count: 2_000), 64),
        (SceneNode(id: "s10", kind: .particles, x: 0, y: 0, w: 1, h: 1, size: 0.1, count: 2_000), 479),
        (SceneNode(id: "s20", kind: .particles, x: 0, y: 0, w: 1, h: 1, size: 0.2, count: 2_000), 557),
    ]
    for (node, measuredWorst) in cases {
        #expect(SceneCost.nodeCost(node) * SceneCost.frameSafetyFactor >= measuredWorst, "\(node.id)")
    }
}

@Test func staticScenePriceIsUnchanged() throws {
    let nodes = (0..<12).map { index in
        SceneNode(id: "r\(index)", kind: .rect, x: 0, y: 0, w: 0.1, h: 1, fill: "#000000")
    }
    let estimate = SceneCost.estimate(SceneV1(style: .motion, nodes: nodes))
    #expect(abs(estimate.frameMilliseconds - (130 + 12 * 12 * 0.1)) < 1e-9)
    #expect(abs(estimate.frameMillisecondsWithSafetyFactor - 216.6) < 1e-9)
    #expect(!estimate.isOverBudget)
}

@Test func animatedRectanglesPriceWorstFrameAndAreRefused() throws {
    let nodes = (0..<12).map { index in
        SceneNode(id: "r\(index)", kind: .rect, anim: [
            SceneAnimationTrack(prop: "w", keys: [
                .init(t: 0, value: .number(0.1)),
                .init(t: 1, value: .number(1.0)),
            ]),
        ], x: 0, y: 0, w: 0.1, h: 1, fill: "#000000")
    }
    let estimate = SceneCost.estimate(SceneV1(style: .motion, nodes: nodes))
    #expect(abs(estimate.frameMillisecondsWithSafetyFactor - 411) < 1e-9)
    #expect(estimate.isFrameOverBudget)
    #expect(estimate.isOverBudget)
}

@Test func pathologicalAnimationsCannotSlipUnderTheGate() throws {
    let dust = SceneNode(id: "dust", kind: .particles, anim: [
        SceneAnimationTrack(prop: "size", keys: [
            .init(t: 0, value: .number(0.05)),
            .init(t: 0.5, value: .number(0.05)),
            .init(t: 1, value: .number(100)),
        ]),
    ], x: 0, y: 0, w: 1, h: 1, size: 0.05, color: "#FFFFFF", count: 2_000)
    let particles = SceneCost.estimate(SceneV1(style: .pixel, nodes: [dust]))
    #expect(particles.isNodeOverBudget)
    #expect(particles.overBudgetNodeIDs == ["dust"])

    let zoomedNodes = (0..<12).map { index in
        SceneNode(id: "r\(index)", kind: .rect, x: 0, y: 0, w: 0.6, h: 1, fill: "#000000")
    }
    let zoomed = SceneV1(style: .motion, nodes: zoomedNodes, camera: [
        SceneCameraKeyframe(t: 0, scale: 1, x: 0, y: 0),
        SceneCameraKeyframe(t: 1, scale: 2, x: 0, y: 0),
    ])
    #expect(SceneCost.estimate(zoomed).isFrameOverBudget)

    let stroked = SceneNode(id: "s", kind: .rect, x: 0, y: 0, w: 0.98, h: 0.98,
                            strokeW: 0.05, stroke: "#FFFFFF")
    #expect(abs(SceneCost.nodeCost(stroked) - 12) < 1e-9)
}
