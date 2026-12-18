import CoreImage
import CoreText
import Metal
import StudioCore

// Research-only driver. Linked to the actual Core values, T025 primitives and T028 evaluator.
// T026/T027 are not required for this measurement: the missing node/effect passes mirror the
// native paths from the R-03/R-06 prototype; no provider, export, or T041 admission is called.
@main
private enum Calibration {
    static let bounds = CGRect(x: 0, y: 0, width: SceneRenderer.width, height: SceneRenderer.height)
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    static let clock = ContinuousClock()
    static let samples = 10

    struct Slots: Decodable {
        let productName: LocalizedText
        let lines: [String: LocalizedText]
        let facts: [String: LocalizedText]

        func text(_ slot: SceneTextSlot, language: EditionLanguage) -> String? {
            switch slot {
            case .productName: productName[language]
            case let .line(id): lines[id]?[language]
            case let .fact(id): facts[id]?[language]
            case let .label(name): SceneLabels.text(for: name, language: language)
            }
        }
    }

    struct Random {
        var seed: UInt64
        mutating func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / Double(1 << 53)
        }
    }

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
                        report("\(mode) \(scene.style.rawValue)-\(language) t=\(times[peak].formatted(.number.precision(.fractionLength(4)))) scan=\(fmt(scan[peak].elapsed)) first=\(fmt(cold.elapsed))", estimate, draws)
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
            var nodes = Array(original.prefix(16))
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
        let raster = Raster(context: context, space: Calibration.space, width: CGFloat(w), height: CGFloat(h), palette: scene.palette)
        try raster.gradient(in: raster.bounds, top: scene.background.top, bottom: scene.background.bottom)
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
                try raster.draw(node, at: node.id)
                result.shapes += Calibration.milliseconds(since: start)
            case .text, .pixelGrid, .particles:
                try measureExtra(node, raster: raster, slots: slots, language: language)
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
            image = try measureEffect(effect, image: image, ci: ci)
            result.effects[effect.kind, default: 0] += Calibration.milliseconds(since: start)
        }
        assert(image.width == width && image.height == height)
        result.elapsed = Calibration.milliseconds(since: started)
        return result
    }

    private static func measureEffect(_ effect: SceneEffect, image: CGImage, ci: CIContext) throws -> CGImage {
        let amount = effect.amount ?? 0
        switch effect.kind {
        case .grain, .scanlines:
            let context = try bitmap(width: width, height: height, space: Calibration.space)
            context.draw(image, in: Calibration.bounds)
            if effect.kind == .grain {
                var random = Calibration.Random(seed: 99)
                let lights = [CGColor(gray: 0, alpha: amount * 0.12), CGColor(gray: 1, alpha: amount * 0.12)]
                for _ in 0..<60_000 {
                    let shade = random.next() > 0.5 ? 1 : 0
                    context.setFillColor(lights[shade])
                    context.fill(CGRect(x: Int(random.next() * Double(width)), y: Int(random.next() * Double(height)), width: 2, height: 2))
                }
            } else {
                context.setFillColor(CGColor(gray: 0, alpha: amount * 0.5))
                for y in stride(from: 0, to: height, by: 6) { context.fill(CGRect(x: 0, y: y, width: width, height: 3)) }
            }
            guard let output = context.makeImage() else { throw Issue.graphicsUnavailable }
            return output
        case .bloom, .vignette, .posterize:
            let input = CIImage(cgImage: image)
            let output: CIImage
            switch effect.kind {
            case .bloom: output = input.applyingFilter("CIBloom", parameters: ["inputRadius": 20.0, "inputIntensity": amount])
            case .vignette: output = input.applyingFilter("CIVignette", parameters: ["inputRadius": 2.0, "inputIntensity": amount * 2])
            case .posterize: output = input.applyingFilter("CIColorPosterize", parameters: ["inputLevels": effect.levels ?? 4])
            default: preconditionFailure("not a Core Image effect")
            }
            guard let pixels = ci.createCGImage(output, from: Calibration.bounds, format: .RGBA8,
                                                colorSpace: Calibration.space, deferred: false) else {
                throw Issue.graphicsUnavailable
            }
            return pixels
        }
    }

    private static func measureExtra(_ node: SceneNode, raster: Raster, slots: Calibration.Slots, language: EditionLanguage) throws {
        guard let x = node.x, let y = node.y else { throw Issue.graphicsUnavailable }
        let (width, height, context) = (raster.width, raster.height, raster.context)
        let px = x * width, py = y * height
        switch node.kind {
        case .text:
            guard let slot = node.slot, let text = slots.text(slot, language: language), let size = node.size,
                  let token = node.color else { throw SceneRenderer.Issue.graphicsUnavailable }
            let color = try raster.color(token, at: node.id)
            let font = node.weight == .bold ? "HelveticaNeue-Bold" : "HelveticaNeue"
            func makeLine(_ size: CGFloat) -> CTLine {
                CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                    .init(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, size, nil),
                    .init(kCTForegroundColorAttributeName as String): color,
                ]))
            }
            let align = node.align ?? .center
            let available = align == .left ? width - px : align == .right ? px : 2 * min(px, width - px)
            var line = makeLine(size * width)
            var extent = CTLineGetTypographicBounds(line, nil, nil, nil)
            if extent > available, available > 0 {
                line = makeLine(size * width * available / extent)
                extent = CTLineGetTypographicBounds(line, nil, nil, nil)
            }
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            context.textPosition = CGPoint(x: px - (align == .center ? extent / 2 : align == .right ? extent : 0), y: py)
            CTLineDraw(line, context)
        case .pixelGrid:
            guard let rows = node.rows, let columns = rows.first?.count, columns > 0,
                  let colors = node.colors, let w = node.w else { throw SceneRenderer.Issue.graphicsUnavailable }
            let cell = w * width / Double(columns)
            let paints = try colors.mapValues { try raster.color($0, at: node.id) }
            for (row, line) in rows.enumerated() {
                for (column, glyph) in line.enumerated() {
                    guard let paint = paints[String(glyph)] else { continue }
                    context.setFillColor(paint)
                    context.fill(CGRect(x: px + Double(column) * cell, y: py + Double(row) * cell, width: cell, height: cell))
                }
            }
        case .particles:
            guard let count = node.count, let size = node.size, let token = node.color,
                  let w = node.w, let h = node.h else { throw SceneRenderer.Issue.graphicsUnavailable }
            context.setFillColor(try raster.color(token, at: node.id))
            var random = Calibration.Random(seed: UInt64(bitPattern: Int64(node.seed ?? 0)) &+ 1)
            for _ in 0..<count {
                let diameter = size * width * (0.5 + random.next())
                context.fillEllipse(in: CGRect(x: px + random.next() * w * width, y: py + random.next() * h * height,
                                               width: diameter, height: diameter))
            }
        default:
            throw SceneRenderer.Issue.unsupportedNode(node.kind)
        }
    }
}
