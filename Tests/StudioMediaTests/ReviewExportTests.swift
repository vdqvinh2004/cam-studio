import CoreGraphics
import Foundation
import StudioCore
import Testing
@testable import StudioMedia

@Test func nativePhotoMotionPreservesInputAndChangesWithFrame() throws {
    let source = try fixturePhoto(.png)
    let photo = try withMediaFixture(source, name: "photo.png") {
        try MediaAdmission.importFile($0, kind: .photo, provenance: fixtureRights, exportUse: .cleared)
    }
    let shot = Shot(id: UUID(), range: .init(start: 30, end: 60), visual: .init(
        template: .photoMotion, palette: .cool,
        layers: [.photo(.init(assetDigest: photo.asset.digest, illustrative: false)), .productName],
        keyframes: [.init(frame: 0), .init(frame: 29, scale: 1.2, x: 0.07, y: -0.03)]))
    let prepared = try ShotRenderer.prepare(shot, productName: "Bình Sao", assets: [photo], mode: .photoAndNative)
    let first = try prepared.frame(at: 30)
    #expect(first.width == 1080 && first.height == 1920)
    #expect(try pixels(first) == pixels(prepared.frame(at: 30)))
    #expect(try pixels(first) != pixels(prepared.frame(at: 59)))
    #expect(photo.bytes == source)
    #expect(throws: ShotRenderer.Issue.invalidFrame) { try prepared.frame(at: 60) }
}

@Test func nativeChoiceRejectsGeneratedPhotosAndRequiresIllustrativeMark() throws {
    let provenance = Asset.Provenance(origin: .generated(provider: "Fixture", revision: "1"),
                                      source: "Synthetic illustration", rights: "Test-owned")
    let still = try withMediaFixture(try fixturePhoto(.png), name: "fixture.png") {
        try MediaAdmission.importFile($0, kind: .photo, provenance: provenance, exportUse: .cleared)
    }
    func shot(illustrative: Bool) -> Shot {
        .init(id: UUID(), range: .init(start: 0, end: 300), visual: .init(template: .photoMotion, palette: .warm,
              layers: [.photo(.init(assetDigest: still.asset.digest, illustrative: illustrative))]))
    }
    #expect(throws: ShotRenderer.Issue.generatedVisualNotSelected) {
        try ShotRenderer.prepare(shot(illustrative: true), productName: "Fixture", assets: [still], mode: .photoAndNative)
    }
    #expect(throws: ShotRenderer.Issue.invalidVisual) {
        try ShotRenderer.prepare(shot(illustrative: false), productName: "Fixture", assets: [still], mode: .admittedVisuals)
    }
    let illustrative = try ShotRenderer.prepare(shot(illustrative: true), productName: "Fixture", assets: [still], mode: .admittedVisuals)
    #expect(try illustrative.frame(at: 299).height == 1920)
}

@Test func productCardIsNativeAndGradeChangesItsPixels() throws {
    func render(_ grade: ShotGrade) throws -> CGImage {
        let shot = Shot(id: UUID(), range: .init(start: 0, end: 300), visual: .init(
            template: .productCard, palette: .warm, layers: [.accent, .productName], grade: grade))
        return try ShotRenderer.prepare(shot, productName: "Bình Sao", assets: [], mode: .photoAndNative).frame(at: 0)
    }
    #expect(try pixels(render(.darker)) != pixels(render(.neutral)))
}

@Test func recordingMixKeepsScriptTimingNormalizesAndDucksMusic() throws {
    let line = ScriptLine(id: UUID(), text: "Bình Sao")
    let cue = CaptionCue(lineID: line.id, text: line.text, range: .init(start: 48_000, end: 96_000))
    let narration = try fixtureAudio(kind: .narration, frames: 144_000) { frame in
        (48_000..<96_000).contains(frame) ? fixtureTone(frame, frequency: 600) : 0
    }
    let music = try fixtureAudio(kind: .music, frames: 144_000) { fixtureTone($0, frequency: 1000) }
    let effect = try fixtureAudio(kind: .effect, frames: 2_400) { fixtureTone($0, frequency: 1400) }
    let edition = CutEdition(language: .vi, script: [line], voice: .recording(assetDigest: narration.asset.digest), captions: [cue])
    let mix = try ReviewAudio.mix(edition: edition, narration: narration, music: music,
                                   effects: [.init(asset: effect, startSample: 24_000, gain: 0.2)])
    #expect(mix.asset.asset.kind == .mix)
    #expect(mix.captions == [cue])
    #expect(abs(mix.loudness.integratedLUFS + 23) <= 0.5)
    #expect(mix.loudness.truePeakDBTP <= -1)
    let pcm = try ReviewAudio.decode(mix.asset)
    #expect(pcm.count == 2 * 48_000 * 30)
    func musicAmplitude(at start: Int) -> Double {
        abs((start..<(start + 4_800)).reduce(0.0) { value, i in
            value + Double(pcm[2 * i]) * sin(2 * .pi * 1000 * Double(i) / 48_000)
        })
    }
    #expect(musicAmplitude(at: 60_000) < musicAmplitude(at: 12_000) / 3)
    #expect(throws: ReviewAudio.Issue.timingConflict) {
        try ReviewAudio.mix(edition: edition, narration: narration, music: nil,
                            effects: [.init(asset: effect, startSample: 1_440_000 - 1, gain: 0.2)])
    }
}

@Test func r128MeterDistinguishesTruePeakAndSamplePeak() throws {
    func stereoSine(_ frequency: Double, phase: Double = 0) -> [Float] {
        (0..<48_000).flatMap { frame in
            let signal = Float(0.1 * sin(2 * .pi * frequency * Double(frame) / 48_000 + phase))
            return [signal, signal]
        }
    }
    let reference = try ReviewAudio.measure(stereoSine(1_000))
    #expect(abs(reference.integratedLUFS + 20) < 0.15)
    #expect(abs(reference.truePeakDBTP + 20) < 0.15)
    let undersampledPeak = try ReviewAudio.measure(stereoSine(12_000, phase: .pi / 4))
    #expect(undersampledPeak.truePeakDBTP > -21.5) // Sample-peak-only measurement would read −23.01 dBFS.
}

@Test func rejectsUnclearedAndOutOfCutNarration() throws {
    let audio = try fixtureAudio(kind: .narration, frames: 4_800, use: .unknown)
    let line = ScriptLine(id: UUID(), text: "Fixture")
    func edition(_ audio: MediaAdmission.Admitted) -> CutEdition {
        .init(language: .en, script: [line], voice: .recording(assetDigest: audio.asset.digest), captions: [
            .init(lineID: line.id, text: line.text, range: .init(start: 0, end: 4_801))
        ])
    }
    #expect(throws: MediaAdmission.Issue.exportRights) {
        try ReviewAudio.mix(edition: edition(audio), narration: audio, music: nil)
    }
    let cleared = try fixtureAudio(kind: .narration, frames: 4_800)
    #expect(throws: ReviewAudio.Issue.timingConflict) {
        try ReviewAudio.mix(edition: edition(cleared), narration: cleared, music: nil)
    }
}

@Test func boundedScoreProducesMIDIAndRejectsInvalidNotes() throws {
    let note = ReviewScore.Note(startTick: 0, endTick: 480, pitch: 60, velocity: 96)
    let score = ReviewScore(tempo: 120, tracks: [.init(program: 0, notes: [note])])
    let midi = try score.midi()
    #expect(midi.bytes.prefix(4) == Data("MThd".utf8))
    #expect(midi.asset.format == .mid)
    #expect(try MediaAdmission.admit(midi.asset, bytes: midi.bytes) == midi)
    let seventeenthVoice = (0..<17).map { ReviewScore.Note(startTick: 0, endTick: 480, pitch: 48 + $0, velocity: 96) }
    #expect(throws: ReviewScore.Issue.invalidScore) {
        try ReviewScore(tempo: 120, tracks: [.init(program: 0, notes: seventeenthVoice)]).midi()
    }
    #expect(throws: ReviewScore.Issue.invalidScore) {
        try ReviewScore(tempo: 120, tracks: [.init(program: 0, notes: [.init(startTick: 0, endTick: 28_801, pitch: 60, velocity: 127)])]).midi()
    }
}

@Test func nativeSamplerRendersOnlyScheduledSyntheticNotes() throws {
    let score = ReviewScore(tempo: 120, tracks: [.init(program: 0, notes: [
        .init(startTick: 240, endTick: 480, pitch: 60, velocity: 105)
    ])])
    let midi = try score.midi()
    try withMediaFixture(syntheticSoundFont(), name: "synthetic.sf2") { bank in
        let pcm = try ReviewScore.decodeMIDI(midi.bytes).renderPCM(soundBank: bank)
        #expect(pcm.prefix(20_000).allSatisfy { abs($0) < 0.0001 })
        #expect(pcm[26_000..<34_000].contains { abs($0) > 0.001 })
        #expect(pcm.count == 2 * 48_000 * 30)
    }
}

@Test func musicPackDoesNotFallBackOrReuseRejectedConsent() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    #expect(throws: MusicPack.Issue.missing) { try MusicPack.installed(in: root) }
    let staged = root.appending(path: "candidate.sf2")
    try Data("synthetic bad bank".utf8).write(to: staged)
    let approval = MusicPack.approveInstall(in: root)
    await #expect(throws: MusicPack.Issue.unverified) { try await approval.activate(stagedFile: staged) }
    await #expect(throws: MusicPack.Issue.consentConsumed) { try await approval.activate(stagedFile: staged) }
    #expect(throws: MusicPack.Issue.missing) { try MusicPack.installed(in: root) }
}

@Test func voicePackVerificationDrainLeavesExistingStemsAlone() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let staged = root.appending(path: "staged", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let stem = root.appending(path: "accepted.wav")
    let stemBytes = fixtureWAV(frames: 48)
    try stemBytes.write(to: stem)
    let good = Data("verified test-only voice payload".utf8)
    let license = Data("synthetic test rights".utf8)
    try license.write(to: staged.appending(path: "LICENSE"))
    let spec = VoicePack.Offer(revision: "fixture-v1", presets: ["synthetic"], files: [
        .init(path: "LICENSE", source: URL(string: "https://example.invalid/license")!,
              bytes: license.count, sha256: Asset.sha256(of: license)),
        .init(path: "voice/data.bin", source: URL(string: "https://example.invalid/data.bin")!,
              bytes: good.count, sha256: Asset.sha256(of: good))
    ])
    let file = staged.appending(path: "voice/data.bin")
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: false)
    try Data(repeating: 0, count: good.count).write(to: file)
    let bad = VoicePack.Approval(offer: spec, folder: root)
    await #expect(throws: VoicePack.Issue.unverifiedPack) { try await bad.activate(stagedDirectory: staged) }
    await #expect(throws: VoicePack.Issue.consentConsumed) { try await bad.activate(stagedDirectory: staged) }
    try good.write(to: file)
    let cancelled = VoicePack.Approval(offer: spec, folder: root)
    let job = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await cancelled.activate(stagedDirectory: staged)
    }
    await #expect(throws: CancellationError.self) { try await job.value }
    #expect(!FileManager.default.fileExists(atPath: root.appending(path: spec.revision).path))
    #expect(try Data(contentsOf: stem) == stemBytes)
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == ["accepted.wav", "staged"])
    _ = try await VoicePack.Approval(offer: spec, folder: root).activate(stagedDirectory: staged)
    #expect(try Data(contentsOf: root.appending(path: "fixture-v1/voice/data.bin")) == good)
    await #expect(throws: VoicePack.Issue.alreadyInstalled) {
        try await VoicePack.Approval(offer: spec, folder: root).activate(stagedDirectory: staged)
    }
}

@Test func unqualifiedPresetRemainsDisabled() throws {
    #expect(VoicePack.offer.totalBytes > 500_000_000)
    #expect(throws: VoicePack.Issue.runtimeUnqualified) {
        try VoicePack.approveInstall(in: URL(filePath: "/unused"))
    }
}

@Test func srtPreservesUnicodeAndRejectsInvalidRanges() throws {
    let line = ScriptLine(id: UUID(), text: "Bình Sao, đèn dịu.")
    func edition(_ end: Int) -> CutEdition {
        .init(language: .vi, script: [line], captions: [
            .init(lineID: line.id, text: line.text, range: .init(start: 48_047, end: end))
        ])
    }
    let data = try ReviewExport.srt(for: edition(1_440_000))
    #expect(data == Data("1\n00:00:01,000 --> 00:00:30,000\nBình Sao, đèn dịu.\n\n".utf8))
    #expect(throws: ReviewAudio.Issue.timingConflict) { try ReviewExport.srt(for: edition(48_047)) }
    #expect(throws: ReviewAudio.Issue.timingConflict) { try ReviewExport.srt(for: edition(1_440_001)) }
}

@Test func nativeShotMovieReopensAndRefusesNonLocalDataReferences() async throws {
    let shot = Shot(id: UUID(), range: .init(start: 31, end: 35),
                    visual: .init(template: .productCard, palette: .warm, layers: [.productName]))
    let render = try await ReviewExport.renderShot(shot, productName: "Fixture", assets: [], mode: .photoAndNative)
    #expect(try MediaAdmission.admit(render.asset, bytes: render.bytes) == render)
    var modified = render.bytes
    let entry = try #require(modified.range(of: Data([0x75, 0x72, 0x6c, 0x20, 0, 0, 0, 1])))
    modified[entry.upperBound - 1] = 0
    let untrusted = Asset(digest: Asset.sha256(of: modified), kind: .shotRender, format: .mp4,
                          provenance: render.asset.provenance, exportUse: .cleared)
    #expect(throws: MediaAdmission.Issue.invalidMedia) { try MediaAdmission.admit(untrusted, bytes: modified) }
}

@Test(arguments: [EditionLanguage.en, .vi]) func publishesVerifiedMediaPairAndRefusesReplacement(language: EditionLanguage) async throws {
    let fixture = try exportFixture(language: language)
    let root = try temporaryMediaFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    var assets = fixture.assets
    var shots = fixture.episode.shots
    let last = try #require(shots.last)
    let reused = try await ReviewExport.renderShot(last, productName: fixture.episode.brief.productName,
                                                  assets: assets, mode: .photoAndNative)
    assets.append(reused)
    shots[shots.count - 1] = Shot(id: last.id, range: last.range, visual: last.visual, renderAssetDigest: reused.asset.digest)
    let episode = Episode(id: fixture.episode.id, brief: fixture.episode.brief, canonRevisionID: fixture.episode.canonRevisionID,
                          shots: shots, editions: fixture.episode.editions)
    let folder = "Review \(language.rawValue)"
    let start = ContinuousClock.now
    let result = try await ReviewExport.export(episode, language: language, assets: assets,
                                               to: root, folderName: folder, mode: .photoAndNative)
    let elapsed = start.duration(to: .now)
    #expect(result.loudness.meetsDeliveryTarget)
    #expect(result.frameCount == 900)
    let captions = try Data(contentsOf: result.captions)
    let line = language == .en ? "Warm light." : "Ánh đèn ấm."
    #expect(captions == Data("1\n00:00:00,000 --> 00:00:01,500\nBình Sao\n\n2\n00:00:01,500 --> 00:00:03,000\n\(line)\n\n".utf8))
    let old = try Data(contentsOf: result.movie)
    #expect(!old.isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == [folder])
    if ProcessInfo.processInfo.environment["CAMSTUDIO_MEDIA_EVIDENCE"] == "1" {
        print("Media fixture \(language.rawValue): export=\(elapsed), frames=\(result.frameCount), MP4=\(old.count) bytes, SRT=\(captions.count) bytes, LUFS=\(result.loudness.integratedLUFS), dBTP=\(result.loudness.truePeakDBTP)")
    }
    await #expect(throws: ReviewExport.Issue.destinationExists) {
        try await ReviewExport.export(episode, language: language, assets: assets,
                                      to: root, folderName: folder, mode: .photoAndNative)
    }
    #expect(try Data(contentsOf: result.movie) == old)
}

@Test func exportRefusesScenePhotoWithoutExportRights() async throws {
    let fixture = try unclearedSceneFixture()
    let root = try temporaryMediaFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    await #expect(throws: SceneDecodeError(reason: .badReference, path: "nodes[0].assetDigest")) {
        try await ReviewExport.export(fixture.episode, language: .en, assets: fixture.assets,
                                      to: root, folderName: "Uncleared", mode: .photoAndNative)
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
}

@Test func shotRenderRefusesScenePhotoWithoutExportRights() async throws {
    let fixture = try unclearedSceneFixture()
    let shot = Shot(id: fixture.shot.id, range: .init(start: 0, end: 2), visual: fixture.shot.visual)
    await #expect(throws: SceneDecodeError(reason: .badReference, path: "nodes[0].assetDigest")) {
        _ = try await ReviewExport.renderShot(shot, productName: fixture.episode.brief.productName,
                                               assets: fixture.assets, mode: .photoAndNative)
    }
}

@Test func exportCancellationAndMissingVoiceNeverPublish() async throws {
    let fixture = try exportFixture()
    let root = try temporaryMediaFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    await #expect(throws: ReviewAudio.Issue.missingNarration) {
        try await ReviewExport.export(fixture.episode, language: .en, assets: fixture.assets,
                                      to: root, folderName: "Missing", mode: .photoAndNative)
    }
    let cancelled = Task {
        try await ReviewExport.export(fixture.episode, language: .vi, assets: fixture.assets,
                                      to: root, folderName: "Cancelled", mode: .photoAndNative) { progress in
            if progress == .rendering(frame: 1) { withUnsafeCurrentTask { $0?.cancel() } }
        }
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
}

private func unclearedSceneFixture() throws -> (episode: Episode, assets: [MediaAdmission.Admitted], shot: Shot) {
    let productName = "Bình Sao"
    let productLineID = UUID()
    let factLineID = UUID()
    let fact = ProductFact(id: UUID(), text: .init(en: "Warm light.", vi: "Ánh đèn ấm."))
    let narration = try fixtureAudio(kind: .narration, frames: 144_000)
    let voice = VoiceBinding.recording(assetDigest: narration.asset.digest)
    func edition(_ language: EditionLanguage) throws -> CutEdition {
        let script = [
            ScriptLine(id: productLineID, text: productName),
            ScriptLine(id: factLineID, text: fact.text[language], factID: fact.id),
        ]
        let cues = zip(script, [(0, 72_000), (72_000, 144_000)]).map { line, range in
            CaptionCue(lineID: line.id, text: line.text, range: .init(start: range.0, end: range.1))
        }
        return CutEdition(language: language, script: script, voice: voice, captions: cues)
    }
    let mix = try ReviewAudio.mix(edition: try edition(.en), narration: narration, music: nil)
    var editions: [CutEdition] = []
    for language in [EditionLanguage.en, .vi] {
        let draft = try edition(language)
        editions.append(CutEdition(language: language, script: draft.script, voice: voice, captions: draft.captions,
                                   mixAssetDigest: mix.asset.asset.digest))
    }
    let photo = try withMediaFixture(try fixturePhoto(.png), name: "photo.png") {
        try MediaAdmission.importFile($0, kind: .photo, provenance: fixtureRights, exportUse: .unknown)
    }
    let scene = SceneV1(style: .review, palette: ["#101010"],
                        background: .init(top: "#101010", bottom: "#101010"),
                        nodes: [.init(id: "photo", kind: .image, x: 0.25, y: 0.25, w: 0.5, h: 0.5,
                                      assetDigest: photo.asset.digest, fit: .contain)])
    let ranges = [FrameRange(start: 0, end: 450), .init(start: 450, end: 896), .init(start: 896, end: 900)]
    let sceneShot = Shot(id: UUID(), range: ranges[0],
                         visual: .init(template: .scene, palette: .neutral, layers: [.scene(scene)]))
    let shots = [sceneShot] + zip([Palette.cool, .warm], ranges.dropFirst()).map { palette, range in
        Shot(id: UUID(), range: range, visual: .init(template: .productCard, palette: palette, layers: [.accent, .productName]))
    }
    let episode = Episode(id: UUID(), brief: .init(text: "Original fictional product review", productName: productName, facts: [fact]),
                          canonRevisionID: UUID(), shots: shots, editions: editions)
    return (episode, [narration, mix.asset, photo], sceneShot)
}

func exportFixture(language: EditionLanguage = .vi) throws -> (episode: Episode, assets: [MediaAdmission.Admitted]) {
    let name = ScriptLine(id: UUID(), text: "Bình Sao")
    let fact = ProductFact(id: UUID(), text: .init(en: "Warm light.", vi: "Ánh đèn ấm."))
    let claim = ScriptLine(id: UUID(), text: fact.text[language], factID: fact.id)
    let cues: [CaptionCue] = [.init(lineID: name.id, text: name.text, range: .init(start: 0, end: 72_000)),
                             .init(lineID: claim.id, text: claim.text, range: .init(start: 72_000, end: 144_000))]
    let stem = try fixtureAudio(kind: .narration, frames: 144_000) { fixtureTone($0, frequency: language == .en ? 700 : 900) }
    let voice = VoiceBinding.recording(assetDigest: stem.asset.digest)
    let script = [name, claim]
    let draft = CutEdition(language: language, script: script, voice: voice, captions: cues)
    let mix = try ReviewAudio.mix(edition: draft, narration: stem, music: nil)
    let edition = CutEdition(language: language, script: script, voice: voice, captions: cues, mixAssetDigest: mix.asset.asset.digest)
    let ranges = [FrameRange(start: 0, end: 450), .init(start: 450, end: 896), .init(start: 896, end: 900)]
    let shots = zip([Palette.neutral, .cool, .warm], ranges).map { palette, range in
        Shot(id: UUID(), range: range, visual: .init(template: .productCard, palette: palette, layers: [.accent, .productName]))
    }
    let episode = Episode(id: UUID(), brief: .init(text: "Original fictional product review", productName: name.text, facts: [fact]),
                          canonRevisionID: UUID(), shots: shots,
                          editions: [.init(language: language == .en ? .vi : .en, script: [name]), edition])
    return (episode, [stem, mix.asset])
}

func temporaryMediaFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    return folder
}

func fixtureAudio(kind: Asset.Kind, frames: Int, use: Asset.ExportUse = .cleared,
                  signal: (Int) -> Int16 = { fixtureTone($0, frequency: 700) }) throws -> MediaAdmission.Admitted {
    try withMediaFixture(fixtureWAV(frames: frames, signal: signal), name: "synthetic.wav") {
        try MediaAdmission.importFile($0, kind: kind, provenance: fixtureRights, exportUse: use)
    }
}

private func fixtureTone(_ frame: Int, frequency: Double) -> Int16 {
    Int16(4_000 * sin(2 * .pi * frequency * Double(frame) / 48_000))
}

private func pixels(_ image: CGImage) throws -> Data {
    let data = try #require(image.dataProvider?.data)
    return data as Data
}
