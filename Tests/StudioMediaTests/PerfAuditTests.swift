import CoreGraphics
import CryptoKit
import Foundation
import StudioCore
@testable import StudioMedia
import Testing

// Measurement harness for specs/002-scene-dsl/evidence/perf-audit.md items 1, 6, 7.
// Disabled unless run explicitly through scripts/perf-audit.sh (release build).
@Suite("Perf audit measurements")
struct PerfAuditTests {
    private static let framesPerStyle = 6

    @Test("measure release render ms per style and peak RSS for a 5 s scene shot",
          .enabled(if: ProcessInfo.processInfo.environment["CAMSTUDIO_PERF_AUDIT"] == "1"))
    func measureRenderAndShot() async throws {
        let text = try SceneReferenceFixtures.slotTextInput()
        let clock = ContinuousClock()
        func milliseconds(_ duration: Duration) -> Double {
            Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
        }
        func sceneShot(_ style: String, frames: Int) throws -> Shot {
            let reference = try SceneReferenceFixtures.scene(style)
            return Shot(id: UUID(), range: .init(start: 0, end: frames),
                        visual: .init(template: .scene, palette: .neutral, layers: [.scene(reference)]))
        }
        let sampleFrames = [1, 30, 60, 90, 120, 149]
        for style in SceneReferenceFixtures.styles {
            let shot = try sceneShot(style, frames: 150)
            let prepared = try ShotRenderer.prepare(shot, productName: text.productName.en,
                                                    assets: [], mode: .photoAndNative, language: .en,
                                                    lines: text.lines, facts: text.facts,
                                                    localizedProductName: text.productName)
            _ = try prepared.frame(at: shot.range.start)
            let start = clock.now
            for offset in 0..<Self.framesPerStyle {
                _ = try prepared.frame(at: shot.range.start + sampleFrames[offset])
            }
            let elapsed = milliseconds(start.duration(to: .now))
            print(String(format: "perf-style %@ ms_per_frame=%.1f frames=%d",
                         style, elapsed / Double(Self.framesPerStyle), Self.framesPerStyle))
        }

        let root = FileManager.default.temporaryDirectory
            .appending(path: "CamStudioPerf-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let shot = try sceneShot("review", frames: 150)
        let source = try PortraitMovie.FrameSource([shot], productName: text.productName.en,
                                                   assets: [], mode: .photoAndNative, in: root, language: .en,
                                                   lines: text.lines, facts: text.facts)
        let movie = root.appending(path: "review-5s.mp4")
        var checkpoints: [(Int, Int)] = []
        let start = clock.now
        try await PortraitMovie.write(to: movie, frameCount: 150, audio: nil, source: source) { frame in
            if [1, 38, 75, 113, 150].contains(frame) {
                checkpoints.append((frame, Self.peakRSSBytes()))
            }
        }
        let elapsed = Double(milliseconds(start.duration(to: .now))) / 1000
        let rss = Self.peakRSSBytes() / 1_048_576
        let marks = checkpoints.map { "\($0.0):\($0.1 / 1_048_576)MB" }.joined(separator: ",")
        print(String(format: "perf-shot review frames=150 seconds=%.2f peak_rss_mb=%d checkpoints=%@",
                     elapsed, rss, marks))
        #expect(try FileManager.default.attributesOfItem(atPath: movie.path)[.size] as? Int ?? 0 > 0)
        // Validate the encoded stream and print its hash so the export path is proven usable.
        let bytes = try MediaAdmission.readRegularFile(movie, byteLimit: ReviewExport.maximumMovieBytes)
        let hash = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        try await PortraitMovie.check(movie, frameCount: 150, hasAudio: false)
        print("perf-shot stream_sha256=\(hash)")
    }

    @Test("record SHA-256 of every pixel byte for 150 frames per reference style and grain",
          .enabled(if: ProcessInfo.processInfo.environment["CAMSTUDIO_PERF_HASHES"] == "1"))
    func recordFrameHashes() throws {
        let output = try #require(ProcessInfo.processInfo.environment["CAMSTUDIO_PERF_HASHES_OUT"])
        let text = try SceneReferenceFixtures.slotTextInput()
        let input = SceneText.Input(productName: text.productName, lines: text.lines, facts: text.facts)
        var lines: [String] = []
        for style in SceneReferenceFixtures.styles {
            let reference = try SceneReferenceFixtures.scene(style)
            for frame in 0..<150 {
                let image = try SceneRenderer.render(reference, input: input, language: .en,
                                                     time: Double(frame) / 149)
                lines.append("scene \(style) \(frame) \(try Self.pixelHash(image))")
            }
        }
        let grainScene = SceneV1(style: .flat, nodes: [
            .init(id: "bg", kind: .gradient, x: 0, y: 0, w: 1, h: 1, top: "#101010", bottom: "#F0F0F0"),
        ], effects: [SceneEffect(kind: .grain, amount: 0.5)])
        for frame in 0..<150 {
            lines.append("grain flat \(frame) \(try Self.pixelHash(try SceneRenderer.render(grainScene)))")
        }
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: URL(fileURLWithPath: output), options: .atomic)
        print("perf-hashes wrote \(lines.count) lines to \(output)")
    }

    private static func pixelHash(_ image: CGImage) throws -> String {
        let data = try #require(image.dataProvider?.data as Data?)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func peakRSSBytes() -> Int {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        return usage.ru_maxrss
    }
}
