import AVFoundation
import CoreGraphics
import CoreImage
import CryptoKit
import Foundation
import StudioCore
import Synchronization
@testable import StudioMedia
import Testing

@Suite("Parallel scene performance audit", .serialized)
struct ScenePerfAuditTests {
    private static let frames = 150
    private static let lanes = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount))
    private static let enabled = ProcessInfo.processInfo.environment["CAMSTUDIO_SCENE_PERF"] != nil
    private static let output = ProcessInfo.processInfo.environment["CAMSTUDIO_SCENE_PERF"]

    @Test("release render and native encode timings", .enabled(if: Self.enabled))
    func timings() async throws {
        let text = try SceneReferenceFixtures.slotTextInput()
        let root = FileManager.default.temporaryDirectory.appending(path: "scene-perf-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        var movies: [String] = []
        for style in SceneReferenceFixtures.styles {
            let shot = try Self.shot(style)
            let setupStart = ContinuousClock.now
            let renderer = try Self.renderer(shot, language: .en)
            _ = try autoreleasepool { try renderer.frame(at: 0) }
            let setup = Self.seconds(since: setupStart)
            @Sendable func draw(_ frame: Int) throws {
                try autoreleasepool { _ = try renderer.frame(at: frame) }
            }
            let frames = Array(stride(from: 1, to: Self.frames, by: 6))
            var start = ContinuousClock.now
            for frame in frames { try draw(frame) }
            let serial = Self.seconds(since: start)
            start = .now
            try await withThrowingTaskGroup(of: Void.self) { group in
                for lane in 0..<Self.lanes {
                    group.addTask {
                        for i in stride(from: lane, to: frames.count, by: Self.lanes) { try draw(frames[i]) }
                    }
                }
                try await group.waitForAll()
            }
            let parallel = Self.seconds(since: start)
            let source = try PortraitMovie.FrameSource([shot], productName: text.productName.en,
                assets: [], mode: .photoAndNative, in: root, lines: text.lines, facts: text.facts)
            let movie = root.appending(path: "\(style).mp4")
            start = .now
            try await PortraitMovie.write(to: movie, frameCount: Self.frames, audio: nil, source: source)
            let export = Self.seconds(since: start)
            var usage = rusage()
            try #require(getrusage(RUSAGE_SELF, &usage) == 0)
            print(String(format: "scene-perf %@ %.4f ms/frame %.2fx (%d lanes) %.2f s export %.0f MiB peak RSS %.2f ms setup/first frame",
                         style, serial * 1000 / Double(frames.count), serial / parallel, Self.lanes, export,
                         Double(usage.ru_maxrss) / 1_048_576, setup * 1000))
            try await PortraitMovie.check(movie, frameCount: Self.frames, hasAudio: false)
            movies.append("\(style) \(try await Self.movieHashes(movie).joined(separator: "\n\(style) "))")
        }
        try Self.save(movies, as: "movies")
    }

    @Test("release SHA-256 of full-resolution reference pixels, EN and VI", .enabled(if: Self.enabled))
    func hashes() async throws {
        var hashes: [String] = []
        let lanes = ProcessInfo.processInfo.environment["CAMSTUDIO_SCENE_PERF_SERIAL"] == "1" ? 1 : Self.lanes
        for style in SceneReferenceFixtures.styles {
            let shot = try Self.shot(style)
            for language: EditionLanguage in [.en, .vi] {
                let renderer = try Self.renderer(shot, language: language)
                let frames = try await withThrowingTaskGroup(of: [(Int, String)].self) { group in
                    for lane in 0..<lanes {
                        group.addTask {
                            try stride(from: lane, to: Self.frames, by: lanes).map { frame in
                                let hash = try autoreleasepool { try Self.imageHash(renderer.frame(at: frame)) }
                                return (frame, "\(style) \(language.rawValue) \(frame) \(hash)")
                            }
                        }
                    }
                    var rows: [(Int, String)] = []
                    for try await result in group { rows.append(contentsOf: result) }
                    return rows.sorted(by: { $0.0 < $1.0 }).map(\.1)
                }
                hashes.append(contentsOf: frames)
            }
        }
        try Self.save(hashes, as: "references")
    }

    @Test("release SHA-256 of the ordered effect corpus", .enabled(if: Self.enabled))
    func effects() throws {
        let effects: [SceneEffect] = [
            .init(kind: .vignette, amount: 0.4), .init(kind: .bloom, amount: 0.3),
            .init(kind: .posterize, levels: 4), .init(kind: .grain, amount: 0.5),
            .init(kind: .scanlines, amount: 0.5),
        ]
        let corpus = effects.map { [$0] } + [effects, Array(effects.reversed()),
            [effects[0], effects[1], effects[2]], [effects[3], effects[4], effects[3]]]
        let contexts = [CIContext(), CIContext(options: [.useSoftwareRenderer: true])]
        var hashes: [String] = []
        for (input, top, bottom) in [("opaque", "#227E37", "#D736E0"), ("alpha", "#227E3766", "#D736E0D0")] {
            let scene = SceneV1(style: .flat, background: .init(top: top, bottom: bottom), nodes: [
                .init(id: "clear", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#00000000"),
            ])
            let image = try SceneRenderer.render(scene)
            for (caseIndex, sequence) in corpus.enumerated() {
                for (backend, context) in contexts.enumerated() {
                    let hash = try autoreleasepool {
                        try Self.imageHash(SceneEffects.apply(sequence, to: image, context: context))
                    }
                    hashes.append("\(input) \(caseIndex) \(backend) \(hash)")
                }
            }
        }
        try Self.save(hashes, as: "effects")
    }

    @Test("release native export pixels for non-neutral grades in both editions", .enabled(if: Self.enabled))
    func graded() async throws {
        let root = try temporaryMediaFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let text = try SceneReferenceFixtures.slotTextInput()
        var hashes: [String] = []
        for style in SceneReferenceFixtures.styles {
            for language in [EditionLanguage.en, .vi] {
                for grade in [ShotGrade.darker, .brighter] {
                    let shot = try Self.shot(style, grade: grade)
                    let source = try PortraitMovie.FrameSource([shot], productName: text.productName.en,
                        assets: [], mode: .photoAndNative, in: root, language: language, lines: text.lines, facts: text.facts)
                    let movie = root.appending(path: "\(style)-\(language.rawValue)-\(grade.rawValue).mp4")
                    let count = 16
                    try await PortraitMovie.write(to: movie, frameCount: count, audio: nil, source: source)
                    try await PortraitMovie.check(movie, frameCount: count, hasAudio: false)
                    let frames = try await Self.movieHashes(movie, count: count)
                    hashes += frames.enumerated().map { "\(style) \(language.rawValue) \(grade.rawValue) \($0.offset) \($0.element)" }
                }
            }
        }
        try Self.save(hashes, as: "graded")
    }

    @Test("release postflight time and delivered audio hashes in both editions", .enabled(if: Self.enabled))
    func av() async throws {
        let root = try temporaryMediaFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        var hashes: [String] = []
        for language in [EditionLanguage.en, .vi] {
            let fixture = try exportFixture(language: language)
            let checks = Mutex<[ContinuousClock.Instant]>([])
            let result = try await ReviewExport.export(fixture.episode, language: language, assets: fixture.assets,
                to: root, folderName: language.rawValue, mode: .photoAndNative) { progress in
                if progress == .checking || progress == .publishing { checks.withLock { $0.append(.now) } }
            }
            let intervals = checks.withLock { $0 }
            try #require(intervals.count == 2)
            let seconds = Self.seconds(since: intervals[0], until: intervals[1])
            print(String(format: "scene-perf %@ AV postflight %.2f ms (AAC checks and 900-frame video check)",
                         language.rawValue, seconds * 1000))
            #expect(result.loudness.meetsDeliveryTarget)
            let pcm = try ReviewAudio.decodeFile(result.movie)
            var digest = SHA256()
            pcm.withUnsafeBytes { digest.update(bufferPointer: $0) }
            hashes.append("\(language.rawValue) \(Self.hex(digest.finalize()))")
        }
        try Self.save(hashes, as: "av")
    }

    private static func shot(_ style: String, grade: ShotGrade = .neutral) throws -> Shot {
        Shot(id: UUID(), range: .init(start: 0, end: frames), visual: .init(template: .scene,
            palette: .neutral, layers: [.scene(try SceneReferenceFixtures.scene(style))], grade: grade))
    }

    private static func renderer(_ shot: Shot, language: EditionLanguage) throws -> ShotRenderer.Prepared {
        let text = try SceneReferenceFixtures.slotTextInput()
        return try ShotRenderer.prepare(shot, productName: text.productName.en, assets: [],
            mode: .photoAndNative, language: language, lines: text.lines, facts: text.facts,
            localizedProductName: text.productName)
    }

    private static func seconds(since start: ContinuousClock.Instant, until end: ContinuousClock.Instant = .now) -> Double {
        let components = start.duration(to: end).components
        return Double(components.seconds) + Double(components.attoseconds) / 1e18
    }

    private static func imageHash(_ image: CGImage) throws -> String {
        let data = try #require(image.dataProvider?.data)
        // Ignore stride padding, which is not an image pixel and can vary by allocator.
        let pointer = try #require(CFDataGetBytePtr(data))
        var hash = SHA256()
        for row in 0..<image.height {
            hash.update(bufferPointer: UnsafeRawBufferPointer(start: pointer + row * image.bytesPerRow,
                                                            count: image.width * 4))
        }
        return hex(hash.finalize())
    }

    private static func movieHashes(_ file: URL, count: Int = frames) async throws -> [String] {
        let asset = AVURLAsset(url: file)
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ])
        try #require(reader.canAdd(output))
        let provider = reader.outputProvider(for: output)
        try reader.start()
        var hashes: [String] = []
        while let sample = try await provider.next() {
            guard case let .pixelBuffer(pixel) = sample.content else { throw ReviewExport.Issue.decodeFailed }
            let digest = pixel.accessUnsafeRawPlaneBytes { planes in
                var hash = SHA256()
                for plane in planes {
                    for row in 0..<ShotRenderer.height {
                        hash.update(bufferPointer: UnsafeRawBufferPointer(
                            start: plane.bytes.baseAddress?.advanced(by: row * plane.properties.bytesPerRow),
                            count: ShotRenderer.width * 4))
                    }
                }
                return hash.finalize()
            }
            hashes.append(hex(digest))
        }
        try #require(hashes.count == count)
        return hashes
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func save(_ rows: [String], as name: String) throws {
        let root = try #require(output)
        try Data((rows.joined(separator: "\n") + "\n").utf8).write(to: URL(fileURLWithPath: root)
            .appending(path: "\(name).sha256"), options: .atomic)
    }
}
