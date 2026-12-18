import CoreGraphics
import Darwin
import Foundation
import StudioCore

// T083 shipping-path measurements: no provider, export publishing, or synthetic renderer copy.
@main
private enum SceneMeasure {
    static let clock = ContinuousClock()

    static func milliseconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) * 1_000 + Double(parts.attoseconds) / 1e15
    }

    static func seconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }

    static func fmt(_ value: Double, _ places: Int = 3) -> String {
        String(format: "%.\(places)f", value)
    }

    static func median(_ sorted: [Double]) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let middle = sorted.count / 2
        return sorted.count % 2 == 0 ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    static func main() async throws {
        let arguments = CommandLine.arguments
        guard arguments.count >= 3 else {
            throw NSError(domain: "usage: measure <frame-draw|shot-export> <repo> [style] [language]", code: 2)
        }
        let mode = arguments[1]
        let repo = URL(fileURLWithPath: arguments[2], isDirectory: true)
        let slots = try JSONDecoder().decode(
            SceneText.Input.self,
            from: Data(contentsOf: repo.appending(path: "Tests/StudioMediaTests/Fixtures/Scenes/slot-text.json")))
        let referenceDirectory = repo.appending(path: "Tests/StudioCoreTests/Fixtures/Scenes/reference",
                                                directoryHint: .isDirectory)
        let filter = arguments.count > 3 ? arguments[3] : nil

        switch mode {
        case "frame-draw":
            for style in SceneStyle.allCases {
                if let filter, filter != style.rawValue { continue }
                let scene = try SceneV1.decode(Data(contentsOf: referenceDirectory.appending(path: "\(style.rawValue).json")))
                let languages: [EditionLanguage] = scene.nodes.contains { $0.kind == .text } ? [.en, .vi] : [.en]
                let moving = !scene.camera.isEmpty || scene.nodes.contains { !$0.anim.isEmpty }
                for language in languages {
                    // One unmeasured warm-up draw; static references then repeat 10 times, motion sweeps 150 frames.
                    _ = try autoreleasepool {
                        try SceneRenderer.render(scene, input: slots, language: language, time: 0)
                    }
                    let times = moving ? (0..<150).map { Double($0) / 149 } : Array(repeating: 0, count: 10)
                    var samples: [(time: Double, ms: Double)] = []
                    samples.reserveCapacity(times.count)
                    for time in times {
                        let start = clock.now
                        _ = try autoreleasepool {
                            try SceneRenderer.render(scene, input: slots, language: language, time: time)
                        }
                        samples.append((time, milliseconds(start.duration(to: clock.now))))
                    }
                    let sorted = samples.map(\.ms).sorted()
                    let worst = samples.max { $0.ms < $1.ms } ?? (0, 0)
                    print("frame-draw style=\(style.rawValue) language=\(language.rawValue) mode=\(moving ? "sweep150" : "repeat10") draws=\(samples.count) median_ms=\(fmt(median(sorted))) worst_ms=\(fmt(sorted.last ?? 0)) worst_t=\(fmt(worst.time, 4))")
                }
            }
        case "shot-export":
            guard arguments.count >= 4, let style = SceneStyle(rawValue: arguments[3]) else {
                throw NSError(domain: "usage: measure shot-export <repo> <style> [language]", code: 2)
            }
            let language: EditionLanguage = arguments.count > 4 ? (EditionLanguage(rawValue: arguments[4]) ?? .en) : .en
            let scene = try SceneV1.decode(Data(contentsOf: referenceDirectory.appending(path: "\(style.rawValue).json")))
            let shot = Shot(id: UUID(), range: FrameRange(start: 0, end: 150),
                            visual: ShotVisual(template: .scene, palette: .neutral, layers: [.scene(scene)],
                                               keyframes: scene.cameraKeyframes(frameCount: 150),
                                               grade: .neutral))
            let productName = slots.productName[language]
            let start = clock.now
            let rendered = try await ReviewExport.renderShot(
                shot, productName: productName, assets: [], mode: .photoAndNative,
                language: language, lines: slots.lines, facts: slots.facts)
            let elapsed = seconds(start.duration(to: clock.now))
            var usage = rusage()
            guard getrusage(RUSAGE_SELF, &usage) == 0 else { throw NSError(domain: "getrusage", code: 1) }
            print("shot-export style=\(style.rawValue) language=\(language.rawValue) frames=150 seconds=\(fmt(elapsed, 4)) peak_rss_bytes=\(usage.ru_maxrss) movie_bytes=\(rendered.bytes.count) digest=\(rendered.asset.digest)")
        default:
            throw NSError(domain: "unknown mode \(mode)", code: 2)
        }
    }
}
