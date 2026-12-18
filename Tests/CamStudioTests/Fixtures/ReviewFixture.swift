import AudioToolbox
import AVFoundation
import CoreMedia
import Foundation
import StudioCore
import StudioMedia
import StudioProviders
import Testing
@testable import CamStudio

enum ReviewFixtureError: Error {
    case planningRejected
    case missingMovieTrack
    case invalidMovie
    case audioDecodeFailed
}

/// Declared offline US1 fixture: fictional product, two verified claims, native product-card shots and
/// cleared synthetic recordings (plus alternate cleared narrators for the scoped edit fixture).
enum ReviewFixture {
    static let productName = "Đèn Mini"
    static let prompt = "Explain the controls and the brightness levels in two languages."
    static let facts: [ProductFact] = [
        ProductFact(id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
                    text: .init(en: "Warm light.", vi: "Ánh đèn ấm.")),
        ProductFact(id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
                    text: .init(en: "Three brightness levels.", vi: "Ba mức độ sáng.")),
    ]
    static let narrationFrames = 240_000
    static let cueRanges: [ClosedRange<Int>] = [0...71_999, 72_000...143_999, 144_000...215_999]
    static let primaryTone: [EditionLanguage: Double] = [.en: 440, .vi: 660]
    static let alternateTone: [EditionLanguage: Double] = [.en: 550, .vi: 880]

    static func plan(for brief: ProductBrief, episodeID: UUID, canonRevisionID: UUID) -> Episode {
        let palettes: [Palette] = [.warm, .neutral, .cool]
        let shots = (0..<3).map { index in
            Shot(id: UUID(), range: .init(start: index * 300, end: (index + 1) * 300),
                 visual: .init(template: .productCard, palette: palettes[index],
                               layers: [.accent, .productName]))
        }
        let productLineID = UUID()
        let factLines = brief.facts.map { fact in (fact: fact, id: UUID()) }
        let editions = [EditionLanguage.en, .vi].map { language -> CutEdition in
            var script = [ScriptLine(id: productLineID, text: brief.productName)]
            script += factLines.map { entry in
                ScriptLine(id: entry.id, text: entry.fact.text[language], factID: entry.fact.id)
            }
            return CutEdition(language: language, script: script)
        }
        return Episode(id: episodeID, brief: brief, canonRevisionID: canonRevisionID, shots: shots, editions: editions)
    }

    /// Attaches declared cleared fixture recordings, alternate narrators, cues and measured mixes to a plan.
    static func completed(from planned: Episode) throws -> (episode: Episode, assets: [Asset], media: [String: Data]) {
        var assets: [Asset] = []
        var media: [String: Data] = [:]
        func addRecording(_ frequency: Double, source: String) throws -> (digest: String, admitted: MediaAdmission.Admitted) {
            let admitted = try FixtureMediaCache.recording("review-recording-\(frequency)-\(source)") {
                let bytes = fixtureToneWAV(frequency: frequency, frames: narrationFrames)
                let asset = Asset(digest: Asset.sha256(of: bytes), kind: .narration, format: .wav,
                                  provenance: .init(origin: .userImport, source: source, rights: "Original test recording"),
                                  exportUse: .cleared)
                return try MediaAdmission.admit(asset, bytes: bytes)
            }
            if !assets.contains(where: { $0.digest == admitted.asset.digest }) {
                assets.append(admitted.asset)
                media[admitted.asset.digest] = admitted.bytes
            }
            return (admitted.asset.digest, admitted)
        }
        let editions = try planned.editions.map { edition -> CutEdition in
            let tone = primaryTone[edition.language] ?? 440
            let primary = try addRecording(tone, source: "Fixture primary recording")
            _ = try addRecording(alternateTone[edition.language] ?? 550, source: "Fixture alternate recording")
            let cues = zip(edition.script, cueRanges).map { line, range in
                CaptionCue(lineID: line.id, text: line.text,
                            range: .init(start: range.lowerBound, end: range.upperBound + 1))
            }
            let draft = CutEdition(language: edition.language, script: edition.script,
                                   voice: .recording(assetDigest: primary.digest), captions: cues)
            let cueKey = cues.map { "\($0.range.start)-\($0.range.end)" }.joined(separator: ",")
            let mix = try FixtureMediaCache.mix("review-mix-\(edition.language.rawValue)-\(cueKey)") {
                try ReviewAudio.mix(edition: draft, narration: primary.admitted, music: nil)
            }
            assets.append(mix.asset.asset)
            media[mix.asset.asset.digest] = mix.asset.bytes
            return CutEdition(language: edition.language, script: edition.script,
                              voice: .recording(assetDigest: primary.digest), captions: cues,
                              mixAssetDigest: mix.asset.asset.digest)
        }
        let episode = Episode(id: planned.id, brief: planned.brief, canonRevisionID: planned.canonRevisionID,
                              shots: planned.shots, editions: editions)
        return (episode, assets, media)
    }

    /// Runs the app path: prompt brief → fixture planner via explicit consent → fixture recordings/mix →
    /// save → offline reopen.
    @MainActor
    static func makeProject(in root: URL) async throws -> (document: StudioDocument, url: URL) {
        let url = root.appending(path: "US1Fixture.camstudio")
        let document = StudioDocument()
        let workspace = ReviewWorkspace()
        workspace.productName = productName
        workspace.prompt = prompt
        workspace.visuals = .photosAndGraphics
        let undo = UndoManager()
        try workspace.saveBrief(in: document, undoManager: undo)
        let briefEpisode = try #require(document.activeEpisode)
        let brief = ProductBrief(text: briefEpisode.brief.text, productName: briefEpisode.brief.productName, facts: facts)
        let withFacts = Episode(id: briefEpisode.id, brief: brief, canonRevisionID: briefEpisode.canonRevisionID)
        try document.accept(packageWithEpisode(withFacts, extending: document.package), undoManager: undo)

        let route = try #require(ProviderRoute(provider: .claude, capability: .text))
        let session = ReviewSession()
        let proposal = try session.preparePlan(via: route, visuals: .photosAndGraphics, selectedPhotos: [], in: document)
        let client = ReviewProviderClient(plan: { _, _, context, _, _ in
            .success(plan(for: context.brief, episodeID: context.episodeID,
                          canonRevisionID: context.canonRevisionID))
        }, still: { _, _, _, _ in .failure(.denied) })
        let activity = ProviderActivity()
        let started = session.confirm(proposal, in: document, undo: undo, client: client,
                                      activity: activity, authorize: { $0 == route ? fixtureProviderAuthorization($0) : nil })
        let task = try #require(started)
        await task.value
        guard session.status == .accepted, let planned = document.activeEpisode else {
            throw ReviewFixtureError.planningRejected
        }
        let completed = try completed(from: planned)
        try document.accept(packageWithEpisode(completed.episode, extending: document.package,
                                               assets: completed.assets, media: completed.media),
                            undoManager: undo)
        _ = try ProjectPackageIO.save(document.package, to: url, expecting: nil)
        let reopenedPackage = try ProjectPackageIO.read(from: url)
        let reopened = StudioDocument()
        let token = reopenedPackage.graph.project.saveToken
        try await reopened.apply(snapshot: .init(package: reopenedPackage, publicationToken: token,
                                                 openedToken: token, documentURL: url), previous: nil)
        return (reopened, url)
    }
}

func fixtureToneWAV(frequency: Double, frames: Int = 144_000) -> Data {
    var wav = Data()
    func tag(_ text: String) { wav.append(contentsOf: text.utf8) }
    func number<T: FixedWidthInteger>(_ value: T) {
        var littleEndian = value.littleEndian
        withUnsafeBytes(of: &littleEndian) { wav.append(contentsOf: $0) }
    }
    let sampleCount = frames * 2
    tag("RIFF"); number(UInt32(sampleCount + 36)); tag("WAVE")
    tag("fmt "); number(UInt32(16)); number(UInt16(1)); number(UInt16(1)); number(UInt32(48_000))
    number(UInt32(96_000)); number(UInt16(2)); number(UInt16(16))
    tag("data"); number(UInt32(sampleCount))
    for frame in 0..<frames {
        let value = Int16(4_000 * sin(2 * .pi * frequency * Double(frame) / 48_000))
        number(value)
    }
    return wav
}

struct DeliveredMovieInspection {
    let width: Int
    let height: Int
    let nominalFrameRate: Float
    let duration: Double
    let videoCodec: FourCharCode
    let audioCodec: FourCharCode
    let sampleRate: Double
    let channels: Int
    let loudness: ReviewAudio.Loudness
    let toneFrequency: Double
    let decodedChannels: [Float]
}

func inspectDeliveredMovie(at url: URL) async throws -> DeliveredMovieInspection {
    let asset = AVURLAsset(url: url)
    let duration = try await asset.load(.duration).seconds
    let videos = try await asset.loadTracks(withMediaType: .video)
    let sounds = try await asset.loadTracks(withMediaType: .audio)
    guard videos.count == 1, let video = videos.first, sounds.count == 1, let audio = sounds.first,
          let videoFormat = try await video.load(.formatDescriptions).first,
          let audioFormat = try await audio.load(.formatDescriptions).first,
          let stream = CMAudioFormatDescriptionGetStreamBasicDescription(audioFormat)?.pointee else {
        throw ReviewFixtureError.missingMovieTrack
    }
    let size = try await video.load(.naturalSize)
    let transform = try await video.load(.preferredTransform)
    let displayed = size.applying(transform)
    let width = Int(abs(displayed.width))
    let height = Int(abs(displayed.height))
    let rate = try await video.load(.nominalFrameRate)
    let samples = try decodedAudioFloats(at: url)
    let loudness = try ReviewAudio.measure(samples)
    let left = stride(from: 0, to: min(samples.count, 96_000), by: 2).map { samples[$0] }
    var crossings = 0
    for index in 1..<left.count where left[index - 1] < 0 && left[index] >= 0 { crossings += 1 }
    let tone = Double(crossings) / (Double(left.count) / Double(ReviewAudio.sampleRate))
    return DeliveredMovieInspection(
        width: width, height: height, nominalFrameRate: rate, duration: duration,
        videoCodec: CMFormatDescriptionGetMediaSubType(videoFormat),
        audioCodec: CMFormatDescriptionGetMediaSubType(audioFormat),
        sampleRate: stream.mSampleRate, channels: Int(stream.mChannelsPerFrame),
        loudness: loudness, toneFrequency: tone, decodedChannels: samples)
}

func decodedAudioFloats(at url: URL) throws -> [Float] {
    var reader: ExtAudioFileRef?
    guard ExtAudioFileOpenURL(url as CFURL, &reader) == noErr, let reader else {
        throw ReviewFixtureError.audioDecodeFailed
    }
    defer { ExtAudioFileDispose(reader) }
    var format = AudioStreamBasicDescription(
        mSampleRate: Double(ReviewAudio.sampleRate), mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8,
        mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
    guard ExtAudioFileSetProperty(reader, kExtAudioFileProperty_ClientDataFormat,
                                  UInt32(MemoryLayout.size(ofValue: format)), &format) == noErr else {
        throw ReviewFixtureError.audioDecodeFailed
    }
    let capacity = 8 * 1024
    let byteCount = capacity * 2 * MemoryLayout<Float>.size
    let raw = UnsafeMutableRawPointer.allocate(byteCount: byteCount, alignment: MemoryLayout<Float>.alignment)
    defer { raw.deallocate() }
    var result: [Float] = []
    while true {
        var frames: UInt32 = UInt32(capacity)
        var list = AudioBufferList(mNumberBuffers: 1,
                                   mBuffers: AudioBuffer(mNumberChannels: 2,
                                                         mDataByteSize: UInt32(byteCount), mData: raw))
        guard ExtAudioFileRead(reader, &frames, &list) == noErr else {
            throw ReviewFixtureError.audioDecodeFailed
        }
        if frames == 0 { break }
        let floats = raw.bindMemory(to: Float.self, capacity: Int(frames) * 2)
        result.append(contentsOf: UnsafeBufferPointer(start: floats, count: Int(frames) * 2))
    }
    return result
}
