import Foundation
import StudioCore
import Testing
@testable import StudioMedia

private let realMusicPackEnvironmentKey = "CAMSTUDIO_MUSIC_PACK"
private let realMusicSubsetEnvironmentKey = "CAMSTUDIO_MUSIC_SUBSET"

/// Opt-in release evidence: set CAMSTUDIO_MUSIC_PACK to a directory containing the
/// pinned FluidR3_GM.sf2 (or the file itself). Default tests never need the 148 MB bank.
@Test(.enabled(if: ProcessInfo.processInfo.environment[realMusicPackEnvironmentKey] != nil))
func realFluidR3PackRendersSamplerAndMeetsEncodedLoudness() async throws {
    let environment = ProcessInfo.processInfo.environment
    let configured = try #require(environment[realMusicPackEnvironmentKey])
    let configuredURL = URL(fileURLWithPath: configured)
    let folder = configuredURL.pathExtension.lowercased() == "sf2" ? configuredURL.deletingLastPathComponent() : configuredURL
    let bank = try MusicPack.installed(in: folder)

    let ticksPerSecond = 960.0 // Tempo 120: 480 ticks per beat, two beats per second.
    func note(_ start: Double, _ end: Double, _ pitch: Int, _ velocity: Int = 96) -> ReviewScore.Note {
        .init(startTick: Int((start * ticksPerSecond).rounded()), endTick: Int((end * ticksPerSecond).rounded()),
              pitch: pitch, velocity: velocity)
    }
    let score = ReviewScore(tempo: 120, tracks: [
        .init(program: 0, notes: [
            note(1.0, 1.5, 60), note(1.5, 2.0, 64), note(2.0, 2.5, 67),
            note(2.5, 3.0, 72), note(3.0, 4.0, 76)
        ]),
        .init(program: 32, notes: [
            note(6.0, 7.0, 36), note(7.0, 8.0, 43), note(8.0, 9.5, 48)
        ]),
        .init(program: 48, notes: [
            note(11.0, 13.0, 60), note(11.0, 13.0, 64), note(11.0, 13.0, 67),
            note(13.0, 15.5, 62), note(13.0, 15.5, 65), note(13.0, 15.5, 69)
        ]),
        .init(program: 73, notes: [
            note(17.0, 17.6, 72), note(17.6, 18.2, 76), note(18.2, 18.8, 79),
            note(18.8, 19.4, 84), note(19.4, 21.5, 81)
        ])
    ])
    let midi = try score.midi()
    let renderStart = ContinuousClock.now
    let music = try ReviewScore.render(midi, bank: bank)
    let renderSeconds = elapsed(renderStart.duration(to: .now))
    let musicPCM = try ReviewAudio.decode(music)
    #expect(musicPCM.count == ReviewAudio.sampleCount * 2)

    func rms(seconds range: ClosedRange<Double>) -> Double {
        let first = Int(range.lowerBound * Double(ReviewAudio.sampleRate))
        let last = min(musicPCM.count / 2, Int(range.upperBound * Double(ReviewAudio.sampleRate)))
        var sum = 0.0
        var count = 0
        for frame in first..<last {
            for channel in 0..<2 {
                let value = Double(musicPCM[frame * 2 + channel])
                sum += value * value
                count += 1
            }
        }
        return (sum / Double(max(count, 1))).squareRoot()
    }
    let windows: [(String, ClosedRange<Double>)] = [
        ("program 0 Yamaha Grand Piano", 1.2...4.0),
        ("program 32 Acoustic Bass", 6.2...9.2),
        ("program 48 Strings", 11.2...15.2),
        ("program 73 Flute", 17.2...21.2)
    ]
    for (label, range) in windows {
        let level = rms(seconds: range)
        print("Real music pack window \(label): RMS=\(level)")
        #expect(level > 0.0001, "\(label) produced no audible sampler output")
    }

    if let configuredSubset = environment[realMusicSubsetEnvironmentKey], !configuredSubset.isEmpty {
        let subsetURL = URL(fileURLWithPath: configuredSubset)
        let subset = try MusicPack.installed(in: subsetURL.deletingLastPathComponent())
        let rendered = try ReviewScore.render(midi, bank: subset)
        let subsetPCM = try ReviewAudio.decode(rendered)
        #expect(subset.digest == MusicPack.subsetSHA256)
        #expect(rendered.asset.provenance.source.contains(subset.digest))
        let unsupported = try ReviewScore(tempo: 120, tracks: [.init(program: 1, notes: [note(1, 2, 60)])]).midi()
        #expect(throws: MusicPack.Issue.unsupportedProgram) { try ReviewScore.render(unsupported, bank: subset) }
        let matches = subsetPCM.count == musicPCM.count
            && zip(subsetPCM, musicPCM).allSatisfy { abs($0 - $1) <= 0.000001 }
        print("Real music subset: sha256=\(subset.digest), matchesFull=\(matches)")
        #expect(matches, "subset SF2 playback differs from the pinned full bank for its programs")
    }

    let narration = try fixtureAudio(kind: .narration, frames: 1_296_000) { frame in
        let speaking = (240_000..<384_000).contains(frame) || (1_152_000..<1_296_000).contains(frame)
        return speaking ? Int16(2_400 * sin(2 * .pi * 700 * Double(frame) / 48_000)) : 0
    }
    let name = ScriptLine(id: UUID(), text: "Bình Sao")
    let fact = ProductFact(id: UUID(), text: .init(en: "Warm light.", vi: "Ánh đèn ấm."))
    let voice = VoiceBinding.recording(assetDigest: narration.asset.digest)
    let englishClaim = ScriptLine(id: UUID(), text: fact.text.en, factID: fact.id)
    let englishCues = [
        CaptionCue(lineID: name.id, text: name.text, range: .init(start: 240_000, end: 384_000)),
        CaptionCue(lineID: englishClaim.id, text: englishClaim.text, range: .init(start: 1_152_000, end: 1_296_000))
    ]
    let draft = CutEdition(language: .en, script: [name, englishClaim], voice: voice, captions: englishCues)
    let mix = try ReviewAudio.mix(edition: draft, narration: narration, music: music)
    #expect(mix.loudness.meetsDeliveryTarget)
    print("Real pack sampler: renderSeconds=\(renderSeconds), musicBytes=\(music.bytes.count), mixLUFS=\(mix.loudness.integratedLUFS), mixDBTP=\(mix.loudness.truePeakDBTP)")

    let root = try temporaryMediaFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let paletteRanges: [(Palette, FrameRange)] = [
        (.neutral, .init(start: 0, end: 450)),
        (.cool, .init(start: 450, end: 895)),
        (.warm, .init(start: 895, end: 900))
    ]
    let shots = paletteRanges.map { palette, range in
        Shot(id: UUID(), range: range, visual: .init(template: .productCard, palette: palette, layers: [.accent, .productName]))
    }
    let assets = [narration, music, mix.asset]
    for language in [EditionLanguage.en, .vi] {
        let claim = language == .en ? englishClaim : ScriptLine(id: UUID(), text: fact.text.vi, factID: fact.id)
        let cues = [
            CaptionCue(lineID: name.id, text: name.text, range: .init(start: 240_000, end: 384_000)),
            CaptionCue(lineID: claim.id, text: claim.text, range: .init(start: 1_152_000, end: 1_296_000))
        ]
        let edition = CutEdition(language: language, script: [name, claim], voice: voice, captions: cues,
                                 mixAssetDigest: mix.asset.asset.digest)
        let other = CutEdition(language: language == .en ? .vi : .en, script: [name])
        let brief = ProductBrief(text: "Original fictional product review", productName: name.text, facts: [fact])
        let episode = Episode(id: UUID(), brief: brief, canonRevisionID: UUID(), shots: shots, editions: [other, edition])
        let start = ContinuousClock.now
        let result = try await ReviewExport.export(episode, language: language, assets: assets,
                                                    to: root, folderName: "Real pack \(language.rawValue)",
                                                    mode: .photoAndNative)
        let exportSeconds = elapsed(start.duration(to: .now))
        let delivered = try ReviewAudio.decodeFile(result.movie)
        let deliveredLoudness = try ReviewAudio.measure(delivered)
        #expect(result.loudness.meetsDeliveryTarget)
        #expect(deliveredLoudness.meetsDeliveryTarget)
        #expect(result.frameCount == 900)
        let movieBytes = try Data(contentsOf: result.movie).count
        let srtBytes = try Data(contentsOf: result.captions).count
        print("Real pack \(language.rawValue): exportSeconds=\(exportSeconds), MP4=\(movieBytes) bytes, SRT=\(srtBytes) bytes, AAC LUFS=\(deliveredLoudness.integratedLUFS), dBTP=\(deliveredLoudness.truePeakDBTP)")
    }
}

private func elapsed(_ duration: Duration) -> Double {
    Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
}
