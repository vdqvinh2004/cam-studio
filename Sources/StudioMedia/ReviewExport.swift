import AVFoundation
import Darwin
import Foundation
import StudioCore

public enum ReviewExport {
    public static let maximumMovieBytes = 64 * 1024 * 1024
    public static let maximumCaptionBytes = 80 * 1024

    public enum Issue: Error, Equatable, Sendable {
        case missingEdition, missingMix, invalidDestination, destinationExists, publicationFailed
        case encodeFailed, decodeFailed, outputLimit, timingOutOfRange
    }

    public enum Progress: Equatable, Sendable { case rendering(frame: Int), checking, publishing }

    public struct Result: Sendable {
        public let directory: URL
        public let movie: URL
        public let captions: URL
        public let loudness: ReviewAudio.Loudness
        public let frameCount: Int
    }

    public static func srt(for edition: CutEdition) throws -> Data {
        try ReviewAudio.validateCaptions(edition.captions, script: edition.script)
        func stamp(_ ms: Int) -> String {
            String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1_000 % 60, ms % 1_000)
        }
        let text = edition.captions.enumerated().map { i, cue in
            "\(i + 1)\n\(stamp(cue.range.startMilliseconds)) --> \(stamp(cue.range.endMilliseconds))\n\(cue.text)\n\n"
        }.joined()
        let bytes = Data(text.utf8)
        guard bytes.count <= maximumCaptionBytes else { throw Issue.outputLimit }
        return bytes
    }

    @concurrent public static func export(_ episode: Episode, language: EditionLanguage, assets: [MediaAdmission.Admitted],
                                         approvedFacts: [ProductFact] = [], to parent: URL, folderName: String,
                                         mode: ShotRenderer.Mode,
                                         characters: [String: CharacterDefinition] = [:],
                                         progress: @escaping @Sendable (Progress) -> Void = { _ in }) async throws -> Result {
        try await export(episode, language: language, assets: assets, approvedFacts: approvedFacts,
                         to: parent, folderName: folderName, mode: mode, characters: characters,
                         frameCount: Episode.frameCount, progress: progress)
    }

    /// Internal shortened export for tests that only need to exercise wiring; production always requests the full cut.
    @concurrent static func export(_ episode: Episode, language: EditionLanguage, assets: [MediaAdmission.Admitted],
                                   approvedFacts: [ProductFact] = [], to parent: URL, folderName: String,
                                   mode: ShotRenderer.Mode, characters: [String: CharacterDefinition] = [:],
                                   frameCount: Int,
                                   progress: @escaping @Sendable (Progress) -> Void = { _ in }) async throws -> Result {
        guard (1...Episode.frameCount).contains(frameCount),
              (frameCount * ReviewAudio.sampleRate).isMultiple(of: Episode.framesPerSecond) else {
            throw Issue.timingOutOfRange
        }
        try Task.checkCancellation()
        guard parent.isFileURL, !folderName.isEmpty, !folderName.hasPrefix("."), folderName.utf8.count <= 200,
              !folderName.contains("/"), !folderName.contains(":"),
              !folderName.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { throw Issue.invalidDestination }
        let final = parent.appending(path: folderName, directoryHint: .isDirectory)
        let fm = FileManager.default
        guard !fm.fileExists(atPath: final.path) else { throw Issue.destinationExists }
        guard let edition = episode.edition(language) else { throw Issue.missingEdition }
        guard let voice = edition.voice,
              let narration = assets.first(where: { $0.asset.digest == voice.assetDigest }) else { throw ReviewAudio.Issue.missingNarration }
        try ReviewAudio.requireVoice(narration, for: edition)
        guard let mixDigest = edition.mixAssetDigest,
              let mix = assets.first(where: { $0.asset.digest == mixDigest && $0.asset.kind == .mix }) else { throw Issue.missingMix }
        try mix.requireExportRights()
        try episode.validatePlan(expectedBrief: episode.brief, approvedFacts: approvedFacts, assets: assets.map(\.asset),
                                 characters: characters, requirePairedScriptLines: episode.hasSceneShot)
        guard let lastCue = edition.captions.last, try ReviewAudio.decode(narration).count / 2 >= lastCue.range.end else {
            throw ReviewAudio.Issue.timingConflict
        }
        let sidecar = try srt(for: edition)
        let decoded = try ReviewAudio.decode(mix)
        guard decoded.count == ReviewAudio.sampleCount * 2 else { throw Issue.timingOutOfRange }
        let audioSampleCount = frameCount * ReviewAudio.sampleRate / Episode.framesPerSecond
        let pcm = frameCount == Episode.frameCount ? decoded : Array(decoded.prefix(audioSampleCount * 2))
        let stage = parent.appending(path: ".camstudio-export-\(UUID().uuidString)", directoryHint: .isDirectory)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }
        let stem = "review-\(language.rawValue)"
        let movie = stage.appending(path: "\(stem).mp4")
        let captions = stage.appending(path: "\(stem).srt")
        try sidecar.write(to: captions, options: .withoutOverwriting)
        let visualScratch = stage.appending(path: "visuals", directoryHint: .isDirectory)
        try fm.createDirectory(at: visualScratch, withIntermediateDirectories: false)
        let sceneSlots = sceneTextSlots(for: episode, approvedFacts: approvedFacts)
        let frameSource = try PortraitMovie.FrameSource(episode.shots, productName: episode.brief.productName,
                                                       assets: assets, mode: mode, in: visualScratch,
                                                       language: language, lines: sceneSlots.lines, facts: sceneSlots.facts,
                                                       characters: characters)
        try await PortraitMovie.write(to: movie, frameCount: frameCount, audio: pcm, source: frameSource) { i in
            progress(.rendering(frame: i))
        }
        try fm.removeItem(at: visualScratch)
        progress(.checking)
        try Task.checkCancellation()
        // The closed movie is read-only. Overlap AAC decode/metering with the independent video check.
        async let audioCheck = checkDeliveredAudio(movie, sampleCount: audioSampleCount)
        try await PortraitMovie.check(movie, frameCount: frameCount, hasAudio: true)
        let loudness = try await audioCheck
        guard try MediaAdmission.readRegularFile(captions, byteLimit: maximumCaptionBytes) == sidecar else { throw Issue.publicationFailed }
        progress(.publishing)
        try Task.checkCancellation()
        try publishExclusively(stage, as: final, conflict: Issue.destinationExists, failure: Issue.publicationFailed)
        return Result(directory: final, movie: final.appending(path: movie.lastPathComponent),
                      captions: final.appending(path: captions.lastPathComponent), loudness: loudness, frameCount: frameCount)
    }

    private static func checkDeliveredAudio(_ movie: URL, sampleCount: Int) throws -> ReviewAudio.Loudness {
        let delivered = try ReviewAudio.decodeFile(movie)
        guard abs(delivered.count / 2 - sampleCount) <= 1600 else { throw Issue.timingOutOfRange }
        let loudness = try ReviewAudio.measure(delivered)
        guard loudness.meetsDeliveryTarget else { throw ReviewAudio.Issue.loudnessOutOfRange }
        return loudness
    }

    static func sceneTextSlots(for episode: Episode, approvedFacts: [ProductFact])
        -> (lines: [String: LocalizedText], facts: [String: LocalizedText]) {
        episode.sceneTextSlots(approvedFacts: approvedFacts)
    }

    /// Produce an independently reusable, video-only shot. Uses the same renderer and format as final export.
    @concurrent public static func renderShot(_ shot: Shot, productName: String, assets: [MediaAdmission.Admitted],
                                             mode: ShotRenderer.Mode, language: EditionLanguage = .en,
                                             lines: [String: LocalizedText] = [:],
                                             facts: [String: LocalizedText] = [:],
                                             characters: [String: CharacterDefinition] = [:]) async throws -> MediaAdmission.Admitted {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let movie = root.appending(path: "shot.mp4")
        let fresh = Shot(id: shot.id, range: shot.range, visual: shot.visual)
        let frames = try PortraitMovie.FrameSource([fresh], productName: productName, assets: assets, mode: mode, in: root,
                                                   language: language, lines: lines, facts: facts, characters: characters)
        let count = shot.range.end - shot.range.start
        try await PortraitMovie.write(to: movie, frameCount: count, audio: nil, source: frames)
        try await PortraitMovie.check(movie, frameCount: count, hasAudio: false)
        let bytes = try MediaAdmission.readRegularFile(movie, byteLimit: maximumMovieBytes)
        let asset = Asset(digest: Asset.sha256(of: bytes), kind: .shotRender, format: .mp4,
                          provenance: .init(origin: .rendered(engine: "CamStudio Portrait", revision: "1"),
                                            source: "Native product review shot", rights: "Derived from cleared inputs"), exportUse: .cleared)
        return MediaAdmission.Admitted(asset: asset, bytes: bytes)
    }
}
