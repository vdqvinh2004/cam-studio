import CoreImage
import Metal
import StudioCore

// Research-only driver. Uses the shipping T025/T026/T027 native draw passes and T028 motion math.
// No provider, export, or T041 admission is called.
@main
private enum Calibration {
    static let bounds = CGRect(x: 0, y: 0, width: SceneRenderer.width, height: SceneRenderer.height)
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    static let clock = ContinuousClock()
    static let samples = 10

    typealias Slots = SceneText.Input

    struct Measurement {
        var base = 0.0
        var shapes = 0.0
        var otherNodes = 0.0
        var effects: [SceneEffect.Kind: Double] = [:]
        var largestNode = 0.0
        var elapsed = 0.0
    }

    static func milliseconds(since start: ContinuousClock.Instant) -> Double {
        let d = start.duration(to: clock.now).components
        return Double(d.seconds) * 1_000 + Double(d.attoseconds) / 1e15
    }

    static func main() throws {
        let arguments = CommandLine.arguments
        let repo = URL(fileURLWithPath: arguments[1], isDirectory: true)
        let fixturePath = repo.appending(path: "Tests/StudioCoreTests/Fixtures/Scenes/reference")
        let slots = try JSONDecoder().decode(Slots.self, from: Data(contentsOf: repo.appending(
            path: "Tests/StudioMediaTests/Fixtures/Scenes/slot-text.json")))
        let references = try SceneStyle.allCases.map { style in
            try SceneV1.decode(Data(contentsOf: fixturePath.appending(path: "\(style.rawValue).json")))
        }
        guard let gpu = MTLCreateSystemDefaultDevice() else { throw SceneRenderer.Issue.graphicsUnavailable }
        let options: [CIContextOption: Any] = [.workingColorSpace: space, .outputColorSpace: space, .cacheIntermediates: false]
        for mode in ["gpu", "software"] {
            guard !arguments.contains("--gpu-only") || mode == "gpu" else { continue }
            let context = mode == "gpu" ? CIContext(mtlDevice: gpu, options: options)
                : CIContext(options: options.merging([.useSoftwareRenderer: true]) { _, new in new })
            line("BACKEND \(mode) \(context)")
            if !arguments.contains("--stress-only") {
                for scene in references {
                    let estimate = SceneCost.estimate(scene)
                    let languages: [EditionLanguage] = scene.nodes.contains { $0.kind == .text } ? [.en, .vi] : [.en]
                    for language in languages {
                        func draw(_ t: Double) throws -> Measurement {
                            try SceneRenderer.measure(scene, t: t, slots: slots, language: language, ci: context)
                        }
                        let cold = try draw(0)
                        // Scan every frame of the 5 s / 30 fps target for the only animated reference.
                        let moving = !scene.camera.isEmpty || scene.nodes.contains { !$0.anim.isEmpty }
                        let times = moving ? (0..<150).map { Double($0) / 149 } : [0]
                        let scan = try times.map { try draw($0) }
                        let peak = scan.indices.max { scan[$0].elapsed < scan[$1].elapsed } ?? 0
                        let draws = try (0..<samples).map { _ in try draw(times[peak]) }
                        let label = "\(mode) \(scene.style.rawValue)-\(language)"
                        let sampleTime = String(format: "%.4f", times[peak])
                        report("\(label) t=\(sampleTime) scan=\(fmt(scan[peak].elapsed)) first=\(fmt(cold.elapsed))", estimate, draws)
                        for (phase, record) in [("first", cold), ("scan", scan[peak]), ("repeat", draws.max { $0.elapsed < $1.elapsed } ?? cold)] {
                            if record.elapsed >= SceneLimits.maxFrameCostMs {
                                report("EXCURSION \(label) \(phase)", estimate, [record])
                            }
                        }
                    }
                }
            }
            if arguments.contains("--stress") || arguments.contains("--stress-only") {
                try stress(repo: repo, slots: slots, ci: context, mode: mode)
            }
        }
    }

    static func fmt(_ value: Double) -> String { String(format: "%.2f", value) }

    static func report(_ label: String, _ cost: SceneCost, _ draws: [Measurement]) {
        func describe(_ values: [Double]) -> String {
            let sorted = values.sorted(), midpoint = sorted.count / 2
            let median = sorted.count % 2 == 0 ? (sorted[midpoint - 1] + sorted[midpoint]) / 2 : sorted[midpoint]
            return "\(fmt(median))/\(fmt(sorted.last ?? 0))"
        }
        let effects = Set(draws.flatMap { $0.effects.keys }).sorted { $0.rawValue < $1.rawValue }
            .map { kind in "\(kind.rawValue)=\(describe(draws.map { $0.effects[kind] ?? 0 }))" }.joined(separator: " ")
        line("\(label) estimate=\(fmt(cost.frameMilliseconds))/\(fmt(cost.frameMillisecondsWithSafetyFactor)) estimateNode=\(fmt(cost.maximumNodeMilliseconds)) total=\(describe(draws.map(\.elapsed))) base=\(describe(draws.map(\.base))) largestNode=\(describe(draws.map(\.largestNode))) shapes=\(describe(draws.map(\.shapes))) other=\(describe(draws.map(\.otherNodes))) \(effects)")
    }

    static func line(_ text: String) {
        FileHandle.standardOutput.write(Data((text + "\n").utf8))
    }

    static func stress(repo: URL, slots: Slots, ci: CIContext, mode: String) throws {
        let directory = repo.appending(path: "prototypes/scene-dsl/tests/worst")
        let cases = ["A_path256_fill_stroke", "B_400_rects", "C_400_ellipses", "D_8000_points", "E_grid128",
                     "F_2000_particles", "H_400_gradients", "K_polys256", "S_path_c16_a100", "S_path_c32_a100",
                     "S_path_c64_a100", "S_path_c64_a25", "S_path_c64_a50", "S_path_c256_fillonly"]
        for name in cases {
            let data = try Data(contentsOf: directory.appending(path: "\(name).json"))
            var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            // Measure per-node rates without repeatedly drawing an already-refused 400-node frame.
            let original = object["nodes"] as! [[String: Any]]
            var nodes = Array(original.prefix(name == "K_polys256" ? 2 : 16))
            for i in nodes.indices {
                nodes[i]["id"] = "n\(i)"
                if let path = nodes[i]["d"] as? [Any] { nodes[i]["d"] = Array(path.prefix(SceneLimits.maxPathCommands)) }
                if nodes[i]["kind"] as? String == "particles" {
                    nodes[i]["size"] = SceneLimits.maxParticleSize
                    nodes[i]["preset"] = "scatter"
                }
            }
            object["nodes"] = nodes
            object["style"] = "flat"
            let scene = try SceneV1.decode(JSONSerialization.data(withJSONObject: object))
            try reportStress("\(name)-\(nodes.count)nodes", scene, slots, ci, mode)
        }
        // One nonzero tiny mark keeps the fixture structurally valid; spend is in the effect.
        let mark = SceneNode(id: "mark", kind: .rect, x: 0.1, y: 0.1, w: 0.8, h: 0.8, fill: "#FF204080")
        try reportStress("base", .init(style: .motion, nodes: [mark]), slots, ci, mode)
        for effect in SceneEffect.Kind.allCases {
            let scene = SceneV1(style: .motion, nodes: [mark], effects: [
                effect == .posterize ? .init(kind: effect, levels: 4) : .init(kind: effect, amount: 1),
            ])
            try reportStress("effect-\(effect.rawValue)", scene, slots, ci, mode)
        }
    }

    static func reportStress(_ name: String, _ scene: SceneV1, _ slots: Slots, _ ci: CIContext, _ mode: String) throws {
        if let issue = SceneValidator.validate(scene).issues.first {
            throw SceneDecodeError(reason: issue.reason, path: issue.path, detail: name)
        }
        let draws = try (0..<3).map { _ in try SceneRenderer.measure(scene, t: 1, slots: slots, language: .en, ci: ci) }
        report("\(mode) \(name)", SceneCost.estimate(scene), draws)
    }
}

extension SceneRenderer {
    fileprivate static func measure(_ scene: SceneV1, t: Double, slots: Calibration.Slots, language: EditionLanguage,
                                    ci: CIContext) throws -> Calibration.Measurement {
        let started = Calibration.clock.now
        var result = Calibration.Measurement()
        let w = scene.lowres?[0] ?? width, h = scene.lowres?[1] ?? height
        let context = try bitmap(width: w, height: h, space: Calibration.space)
        context.translateBy(x: 0, y: CGFloat(h))
        context.scaleBy(x: 1, y: -1)
        if scene.lowres != nil {
            context.setAllowsAntialiasing(false)
            context.setShouldAntialias(false)
            context.interpolationQuality = .none
        }
        let raster = Raster(context: context, space: Calibration.space, width: CGFloat(w), height: CGFloat(h),
                            palette: scene.palette, input: slots, language: language, photos: [:],
                            characters: [:],
                            scene: SceneV1(style: scene.style, palette: scene.palette, background: scene.background,
                                           lowres: scene.lowres, nodes: scene.nodes, effects: scene.effects),
                            time: t)
        try paintLock.withLock {
            try raster.gradient(in: raster.bounds, top: scene.background.top, bottom: scene.background.bottom)
        }
        result.base += Calibration.milliseconds(since: started)
        for node in scene.nodes {
            let start = Calibration.clock.now
            context.saveGState()
            defer { context.restoreGState() }
            let camera = SceneMotion.camera(in: scene, at: t, depth: node.depth)
            context.translateBy(x: (0.5 * (1 - camera.scale) + camera.x) * CGFloat(w),
                                y: (0.5 * (1 - camera.scale) + camera.y) * CGFloat(h))
            context.scaleBy(x: camera.scale, y: camera.scale)
            let values = SceneMotion.values(for: node, at: t)
            if case let .number(opacity)? = values["opacity"] { context.setAlpha(opacity) }
            // The only animated property in the four references is opacity. Fail on other inputs.
            guard values.keys.allSatisfy({ $0 == "opacity" }) else { throw Issue.motionUnavailable }
            switch node.kind {
            case .rect, .gradient, .ellipse, .poly, .path:
                try paintLock.withLock { try raster.draw(node, at: node.id) }
                result.shapes += Calibration.milliseconds(since: start)
            case .text, .pixelGrid, .particles:
                try paintLock.withLock { try raster.draw(node, at: node.id) }
                result.otherNodes += Calibration.milliseconds(since: start)
            case .image, .character:
                throw Issue.unsupportedNode(node.kind)
            }
            result.largestNode = max(result.largestNode, Calibration.milliseconds(since: start))
        }
        let snapshot = Calibration.clock.now
        guard var image = context.makeImage() else { throw Issue.graphicsUnavailable }
        if scene.lowres != nil {
            let target = try bitmap(width: width, height: height, space: Calibration.space)
            target.interpolationQuality = .none
            target.draw(image, in: Calibration.bounds)
            guard let upscaled = target.makeImage() else { throw Issue.graphicsUnavailable }
            image = upscaled
        }
        result.base += Calibration.milliseconds(since: snapshot)
        for effect in scene.effects {
            let start = Calibration.clock.now
            image = try paintLock.withLock { try SceneEffects.apply(effect, to: image, context: ci) }
            // Include actual readback for CI effects, even if Core Image defers pixel production.
            switch effect.kind {
            case .bloom, .vignette, .posterize:
                guard image.dataProvider?.data != nil else { throw Issue.graphicsUnavailable }
            case .grain, .scanlines: break
            }
            result.effects[effect.kind, default: 0] += Calibration.milliseconds(since: start)
        }
        assert(image.width == width && image.height == height)
        result.elapsed = Calibration.milliseconds(since: started)
        return result
    }
}
