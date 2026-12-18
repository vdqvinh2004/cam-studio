import AVFoundation
import Darwin
import Foundation
import StudioCore
import Testing
@testable import CamStudio

@Suite @MainActor struct FixtureMeasurementTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CAMSTUDIO_MEASURE_FIXTURE"] == "1",
                   "Run separately with scripts/measure-fixture.sh"))
    func measureOfflineStagingAndBilingualExport() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "CamStudioMeasurement-\(UUID())", directoryHint: .isDirectory)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }

        let clock = ContinuousClock()
        func stage(_ phase: String) async throws -> StudioDocument {
            let folder = root.appending(path: phase, directoryHint: .isDirectory)
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            let start = clock.now
            let run = try await ReviewFixture.makeProject(in: folder)
            let elapsed = seconds(start.duration(to: clock.now))
            let projectBytes = try packageBytes(run.url)
            #expect(projectBytes > 0)
            print("fixture-stage \(phase): seconds=\(decimal(elapsed)) project_bytes=\(projectBytes)")
            return run.document
        }
        _ = try await stage("cold")
        let document = try await stage("warm")

        var usage = rusage()
        try #require(getrusage(RUSAGE_SELF, &usage) == 0)
        print("fixture-stage peak_rss_bytes=\(usage.ru_maxrss)")
        let workspace = ReviewWorkspace()
        let exporter = ReviewExportController(activity: StudioActivity())
        var deliverables: [(EditionLanguage, Double, URL, URL)] = []
        for language in [EditionLanguage.en, .vi] {
            workspace.language = language
            let start = clock.now
            let task = try #require(exporter.export(in: document, workspace: workspace, to: root))
            await task.value
            let elapsed = seconds(start.duration(to: clock.now))
            guard case .finished(_, let movie, let captions, let frames) = exporter.exportStatus else {
                Issue.record("\(language.rawValue) export did not finish: \(exporter.exportStatus)")
                return
            }
            #expect(frames == Episode.frameCount)
            deliverables.append((language, elapsed, movie, captions))
        }
        try #require(getrusage(RUSAGE_SELF, &usage) == 0)
        print("fixture-export peak_rss_bytes=\(usage.ru_maxrss)")
        try #require(getrusage(RUSAGE_CHILDREN, &usage) == 0)
        print("fixture-owned-children peak_rss_bytes=\(usage.ru_maxrss)")

        for (language, elapsed, movie, captions) in deliverables {
            let duration = try await AVURLAsset(url: movie).load(.duration).seconds
            #expect(abs(duration - 30) <= 1.0 / 30)
            let srt = try String(contentsOf: captions, encoding: .utf8)
            #expect(srt.contains(ReviewFixture.productName))
            #expect(ReviewFixture.facts.allSatisfy { srt.contains($0.text[language]) })
            print("fixture-export \(language.rawValue): seconds=\(decimal(elapsed)) encoded_seconds=\(decimal(duration)) realtime_x=\(decimal(duration / elapsed)) movie_bytes=\(try fileBytes(movie)) caption_bytes=\(try fileBytes(captions))")
        }
        #expect(try fm.contentsOfDirectory(atPath: root.path).sorted() == ["Review-en", "Review-vi", "cold", "warm"])
    }

    private func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    private func decimal(_ number: Double) -> String { String(format: "%.3f", number) }

    private func fileBytes(_ url: URL) throws -> Int {
        try #require(url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
    }

    private func packageBytes(_ url: URL) throws -> Int {
        let files = try #require(FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]))
        var bytes = 0
        for case let file as URL in files {
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            if values.isRegularFile == true { bytes += try #require(values.fileSize) }
        }
        return bytes
    }
}
