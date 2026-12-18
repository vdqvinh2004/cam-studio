import AudioToolbox
import CoreMedia
import Foundation
import StudioCore
import StudioMedia
import Testing
@testable import CamStudio

@Suite @MainActor struct ReviewFixtureTests {
    @Test func promptFixtureReopensOfflineAndExportsBothNativeEditions() async throws {
        let root = try fixtureTemporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let run = try await ReviewFixture.makeProject(in: root)
        let document = run.document
        let episode = try #require(document.activeEpisode)
        #expect(episode.brief.productName == ReviewFixture.productName)
        #expect(episode.brief.text == ReviewFixture.prompt)
        #expect(episode.brief.facts == ReviewFixture.facts)
        #expect(episode.shots.count == 3)
        #expect(episode.shots.first?.range == .init(start: 0, end: 300))
        #expect(episode.shots.last?.range == .init(start: 600, end: 900))
        #expect(episode.editions.map(\.language) == [.en, .vi])
        #expect(ReviewExportController.renderMode(for: episode, assets: document.package.graph.assets) == .photoAndNative)
        #expect(try ProjectPackageIO.read(from: run.url).graph.project == document.package.graph.project)

        let workspace = ReviewWorkspace()
        let exporter = ReviewExportController(exportOperation: ExportFixtureSupport.shortPreviewOperation())
        let beforeAssets = document.package.graph.assets
        let beforeMedia = Set(document.package.media.keys)
        for language in [EditionLanguage.en, .vi] {
            workspace.language = language
            let readiness = exporter.readiness(in: document, workspace: workspace)
            guard case .ready(let request) = readiness else {
                return #expect(Bool(false), "expected ready \(language.rawValue), got \(readiness)")
            }
            #expect(request.language == language)
            #expect(request.edition.captions.count == 3)
            #expect(workspace.exportRequest(in: document)?.edition == request.edition)
        }

        // Local preview renders outside the project and cleans up when stopped.
        workspace.language = .en
        let previewTask = try #require(exporter.preview(in: document, workspace: workspace))
        await previewTask.value
        guard case .ready(let previewMovie, let previewCaptions, let previewFolder) = exporter.previewStatus else {
            return #expect(Bool(false), "expected preview ready, got \(exporter.previewStatus)")
        }
        #expect(FileManager.default.fileExists(atPath: previewMovie.path))
        #expect(FileManager.default.fileExists(atPath: previewCaptions.path))
        #expect(previewFolder.path.contains("CamStudioPreview-"))
        exporter.stopPreview()
        #expect(!FileManager.default.fileExists(atPath: previewFolder.path))
        #expect(exporter.player == nil)

        let exportRoot = root.appending(path: "Exports", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: exportRoot, withIntermediateDirectories: false)
        var movies: [EditionLanguage: URL] = [:]
        for language in [EditionLanguage.en, .vi] {
            workspace.language = language
            let task = try #require(exporter.export(in: document, workspace: workspace, to: exportRoot))
            await task.value
            guard case .finished(let folder, let movie, let captions, let frames) = exporter.exportStatus else {
                return #expect(Bool(false), "expected finished \(language.rawValue), got \(exporter.exportStatus)")
            }
            #expect(frames == Episode.frameCount)
            #expect(folder.lastPathComponent == "Review-\(language.rawValue)")
            #expect(movie.lastPathComponent == "review-\(language.rawValue).mp4")
            #expect(captions.lastPathComponent == "review-\(language.rawValue).srt")
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
                    == ["review-\(language.rawValue).mp4", "review-\(language.rawValue).srt"])
            let srt = try String(contentsOf: captions, encoding: .utf8)
            #expect(srt.contains(ReviewFixture.productName))
            #expect(srt.contains(ReviewFixture.facts[0].text[language]))
            #expect(srt.contains(ReviewFixture.facts[1].text[language]))
            let expectedSRT = [
                "1", "00:00:00,000 --> 00:00:01,500", ReviewFixture.productName, "",
                "2", "00:00:01,500 --> 00:00:03,000", ReviewFixture.facts[0].text[language], "",
                "3", "00:00:03,000 --> 00:00:04,500", ReviewFixture.facts[1].text[language], "",
            ].joined(separator: "\n") + "\n"
            #expect(srt == expectedSRT)
            let inspection = try await inspectDeliveredMovie(at: movie)
            #expect(inspection.width == 1080 && inspection.height == 1920)
            #expect(inspection.nominalFrameRate == 30)
            #expect(abs(inspection.duration - 30) <= 1.0 / 30.0 + 0.000_001)
            #expect(inspection.videoCodec == kCMVideoCodecType_H264)
            #expect(inspection.audioCodec == kAudioFormatMPEG4AAC)
            #expect(inspection.sampleRate == 48_000 && inspection.channels == 2)
            #expect(inspection.loudness.meetsDeliveryTarget)
            #expect(abs(inspection.loudness.integratedLUFS + 23) <= 0.5)
            #expect(inspection.loudness.truePeakDBTP <= -1)
            #expect(abs(inspection.decodedChannels.count / 2 - ReviewAudio.sampleCount) <= 1600)
            let expectedTone = ReviewFixture.primaryTone[language] ?? 0
            #expect(abs(inspection.toneFrequency - expectedTone) <= 10)
            if ProcessInfo.processInfo.environment["CAMSTUDIO_US1_EVIDENCE"] == "1" {
                print("US1 fixture \(language.rawValue): frame=\(inspection.width)x\(inspection.height)@\(inspection.nominalFrameRate), duration=\(inspection.duration), LUFS=\(inspection.loudness.integratedLUFS), dBTP=\(inspection.loudness.truePeakDBTP), tone=\(inspection.toneFrequency)Hz, MP4=\((try Data(contentsOf: movie)).count) bytes, SRT=\((try Data(contentsOf: captions)).count) bytes")
            }
            movies[language] = movie
        }
        let enInspection = try await inspectDeliveredMovie(at: try #require(movies[.en]))
        let viInspection = try await inspectDeliveredMovie(at: try #require(movies[.vi]))
        #expect(enInspection.decodedChannels != viInspection.decodedChannels)
        #expect(try FileManager.default.contentsOfDirectory(atPath: exportRoot.path).sorted()
                == ["Review-en", "Review-vi"])

        // Preview-only System Voice is refused for both export and preview, and publishes nothing.
        workspace.language = .en
        workspace.previewVoice = .privateSystemVoice
        #expect(exporter.readiness(in: document, workspace: workspace) == .blocked(.privatePreviewVoice))
        #expect(workspace.exportRequest(in: document) == nil)
        #expect(exporter.export(in: document, workspace: workspace, to: exportRoot, folderName: "PreviewOnly") == nil)
        #expect(exporter.exportStatus == .failed(.blocked(.privatePreviewVoice)))
        #expect(exporter.preview(in: document, workspace: workspace) == nil)
        #expect(exporter.previewStatus == .failed(.blocked(.privatePreviewVoice)))
        #expect(try FileManager.default.contentsOfDirectory(atPath: exportRoot.path).sorted()
                == ["Review-en", "Review-vi"])
        #expect(!FileManager.default.fileExists(atPath: exportRoot.appending(path: "PreviewOnly").path))

        // Export and preview never mutate the accepted project or project folder.
        #expect(document.package.graph.assets == beforeAssets)
        #expect(Set(document.package.media.keys) == beforeMedia)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted()
                == ["Exports", "US1Fixture.camstudio"])
    }
}

private func fixtureTemporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    return folder
}
